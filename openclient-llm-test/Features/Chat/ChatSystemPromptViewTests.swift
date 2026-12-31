//
//  ChatSystemPromptViewTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import UIKit
import XCTest
@testable import openclient_llm

/// Drives the editor's own text view, so the binding between it, the editor and the chat is covered.
@MainActor
final class ChatSystemPromptViewTests: XCTestCase {
    // MARK: - Properties

    private var saveConversation: MockSaveConversationUseCase!
    private var chat: ChatViewModel!
    private var window: UIWindow!
    private var scene: SceneState!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        saveConversation = MockSaveConversationUseCase()
        let conversation = Conversation(title: "Chat", modelId: "gpt-5", systemPrompt: "Original")
        chat = ChatViewModel(
            draftStore: try makeTemporaryChatDraftStore(),
            state: .loaded(.init(conversation: conversation, systemPrompt: "Original")),
            fetchModelsUseCase: MockFetchModelsUseCase(),
            saveConversationUseCase: saveConversation,
            settingsManager: MockSettingsManager(),
            reminderScheduler: MockReminderScheduler()
        )
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: windowScene)
        scene = SceneState()
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        scene = nil
        chat = nil
        saveConversation = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_typing_reachesTheChatOnceTheTypingPauses() async throws {
        // Given
        showEditor(saveDelay: .seconds(1))
        let textView = try await editorTextView()
        XCTAssertEqual(textView.text, "Original")

        // When
        type(", and brief", into: textView)
        let savesWhileTyping = saveConversation.savedConversations.count
        await wait { !self.saveConversation.savedConversations.isEmpty }

        // Then
        XCTAssertEqual(savesWhileTyping, 0)
        XCTAssertEqual(saveConversation.savedConversations.map(\.systemPrompt), ["Original, and brief"])
        XCTAssertEqual(textView.text, "Original, and brief")
    }

    func test_typing_thenSwitchingChats_savesTheLastText() async throws {
        // Given
        showEditor()
        type(", and brief", into: try await editorTextView())

        // When: the chat's view goes away and nothing else holds the chat.
        window.rootViewController = UIViewController()
        chat = nil
        await wait { !self.saveConversation.savedConversations.isEmpty }

        // Then
        XCTAssertEqual(saveConversation.savedConversations.map(\.systemPrompt), ["Original, and brief"])
    }

    func test_typing_thenLeavingTheForeground_savesTheLastText() async throws {
        // Given
        showEditor()
        type(", and brief", into: try await editorTextView())

        // When
        scene.phase = .inactive
        await wait { !self.saveConversation.savedConversations.isEmpty }
        scene.phase = .background

        // Then
        XCTAssertEqual(saveConversation.savedConversations.map(\.systemPrompt), ["Original, and brief"])
    }

    func test_chatPromptChange_showsInTheEditor() async throws {
        // Given
        showEditor()
        let textView = try await editorTextView()

        // When
        chat.send(.systemPromptChanged("From another device"))
        await wait { textView.text != "Original" }

        // Then
        XCTAssertEqual(textView.text, "From another device")
    }
}

// MARK: - Private

/// Stands in for the scene, whose phase a test cannot change.
@Observable
@MainActor
private final class SceneState {
    var phase: ScenePhase = .active
}

private struct EditorHost: View {
    let chat: ChatViewModel
    let saveDelay: Duration
    let scene: SceneState

    var body: some View {
        ChatSystemPromptView(viewModel: chat, isPresented: .constant(true), saveDelay: saveDelay)
            .environment(\.scenePhase, scene.phase)
    }
}

private extension ChatSystemPromptViewTests {
    /// The default delay outlasts the test, so a save comes from the exit under test and not from a pause.
    func showEditor(saveDelay: Duration = .seconds(600)) {
        window.rootViewController = UIHostingController(
            rootView: EditorHost(chat: chat, saveDelay: saveDelay, scene: scene)
        )
        window.makeKeyAndVisible()
    }

    func type(_ text: String, into textView: UITextView) {
        textView.becomeFirstResponder()
        textView.selectedRange = NSRange(location: textView.text.utf16.count, length: 0)
        for character in text { textView.insertText(String(character)) }
    }

    func editorTextView() async throws -> UITextView {
        await wait { self.window.rootViewController.flatMap { Self.textView(in: $0.view) } != nil }
        return try XCTUnwrap(window.rootViewController.flatMap { Self.textView(in: $0.view) })
    }

    static func textView(in view: UIView) -> UITextView? {
        (view as? UITextView) ?? view.subviews.lazy.compactMap { textView(in: $0) }.first
    }

    func wait(until condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
    }
}

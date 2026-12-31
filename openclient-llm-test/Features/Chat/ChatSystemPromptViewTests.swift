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
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: ChatSystemPromptView(viewModel: chat, isPresented: .constant(true))
        )
        window.makeKeyAndVisible()
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        chat = nil
        saveConversation = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_typing_reachesTheChatOnceTheTypingPauses() async throws {
        // Given
        let textView = try await editorTextView()
        XCTAssertEqual(textView.text, "Original")
        textView.becomeFirstResponder()
        textView.selectedRange = NSRange(location: textView.text.utf16.count, length: 0)

        // When
        for character in ", and brief" { textView.insertText(String(character)) }
        let savesWhileTyping = saveConversation.savedConversations.count
        await wait { !self.saveConversation.savedConversations.isEmpty }

        // Then
        XCTAssertEqual(savesWhileTyping, 0)
        XCTAssertEqual(saveConversation.savedConversations.map(\.systemPrompt), ["Original, and brief"])
        XCTAssertEqual(textView.text, "Original, and brief")
    }

    func test_chatPromptChange_showsInTheEditor() async throws {
        // Given
        let textView = try await editorTextView()

        // When
        chat.send(.systemPromptChanged("From another device"))
        await wait { textView.text != "Original" }

        // Then
        XCTAssertEqual(textView.text, "From another device")
    }
}

// MARK: - Private

private extension ChatSystemPromptViewTests {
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

//
//  HomeViewTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import UIKit
import XCTest
@testable import openclient_llm

/// Draws the real root, in the compact layout, and counts the chats it makes.
@MainActor
final class HomeViewTests: XCTestCase {
    // MARK: - Properties

    private var history: ConversationListViewModel!
    private var shortcuts: ShortcutManager!
    private var openedChats: [UUID?] = []
    private var window: UIWindow!
    private let chat = Conversation(title: "Launch plan", modelId: "gpt-5")

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        openedChats = []
        shortcuts = ShortcutManager()
    }

    private func showHome(historyGate: TestAsyncGate? = nil) throws {
        let loadConversations = MockLoadConversationsUseCase()
        loadConversations.result = .success([chat])
        loadConversations.gate = historyGate
        history = ConversationListViewModel(
            loadConversationsUseCase: loadConversations,
            fetchModelsUseCase: MockFetchModelsUseCase(),
            syncConversationsUseCase: MockSyncConversationsUseCase(),
            settingsManager: MockSettingsManager(),
            folderRepository: ListFolderStoreDouble(),
            a2aAgentStore: StubA2AAgentStore(),
            agentConversationRepository: MockConversationRepository()
        )
        let draftStore = try makeTemporaryChatDraftStore()
        let home = HomeView(
            viewModel: HomeViewModel(
                shortcutManager: shortcuts,
                checkNotificationPermissionUseCase: NotificationsDecided(),
                notificationPermissionUseCase: NotificationsDecided()
            ),
            history: history,
            agentChats: A2AOpenChatsViewModel(
                makeRepositories: { [] },
                conversationRepository: MockConversationRepository(),
                connectivity: MockA2AConnectivityMonitor()
            ),
            modelChat: ModelChatOwner(makeChat: { [unowned self] request in
                openedChats.append(request.conversation?.id)
                return ChatViewModel(
                    conversation: request.conversation,
                    draftStore: draftStore,
                    fetchModelsUseCase: MockFetchModelsUseCase(),
                    saveConversationUseCase: MockSaveConversationUseCase(),
                    settingsManager: MockSettingsManager(),
                    reminderScheduler: MockReminderScheduler()
                )
            })
        )
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: home.environment(\.horizontalSizeClass, .compact)
        )
        window.makeKeyAndVisible()
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        history = nil
        shortcuts = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_launch_showsAChatBeforeTheHistoryIsLoaded() async throws {
        // Given: a history that is not read until the test is over.
        let gate = TestAsyncGate()
        try showHome(historyGate: gate)

        // When
        await wait { !self.openedChats.isEmpty }

        // Then
        XCTAssertFalse(history.isLoaded)
        XCTAssertEqual(openedChats.count, 1)
        XCTAssertNotNil(openedChats.first ?? nil)
        let opened = openedChats

        // When: the history arrives, the chat on screen stays.
        await gate.open()
        await wait { self.history.isLoaded }
        try await Task.sleep(for: .milliseconds(200))

        // Then
        XCTAssertEqual(openedChats, opened)
    }

    func test_drawerSearchAndHistoryChanges_makeNoChat() async throws {
        // Given: a chat opened from the history fills the root.
        try showHome()
        await wait { self.history.isLoaded && self.history.onConversationSelected != nil }
        history.send(.conversationTapped(chat))
        await wait { self.openedChats.last == self.chat.id }
        let openings = openedChats
        XCTAssertEqual(openings.last, chat.id, "The root never asked its owner for the chat.")
        let field = try await searchField()
        XCTAssertLessThan(leadingEdge(of: field), 0, "The drawer was already open.")

        // When: the drawer opens, a search is typed, and the history changes.
        shortcuts.pendingAction = .search
        await wait { self.leadingEdge(of: field) > 0 && field.isFirstResponder }
        XCTAssertGreaterThan(leadingEdge(of: field), 0, "The drawer never opened.")
        for character in "plan" { field.insertText(String(character)) }
        await wait { self.history.searchQuery == "plan" }
        XCTAssertEqual(history.searchQuery, "plan")
        await history.reloadConversations()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        // Then
        XCTAssertEqual(openedChats, openings)
    }
}

// MARK: - Private

private extension HomeViewTests {
    func searchField() async throws -> UITextField {
        await wait { self.window.rootViewController.flatMap { Self.textField(in: $0.view) } != nil }
        return try XCTUnwrap(window.rootViewController.flatMap { Self.textField(in: $0.view) })
    }

    static func textField(in view: UIView) -> UITextField? {
        (view as? UITextField) ?? view.subviews.lazy.compactMap { textField(in: $0) }.first
    }

    func leadingEdge(of view: UIView) -> CGFloat {
        view.convert(view.bounds, to: nil).minX
    }

    func wait(until condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
    }
}

private struct NotificationsDecided: NotificationStatusCheckProtocol, NotificationPermissionUseCaseProtocol {
    func execute() async -> NotificationPermissionStatus { .denied }
    func execute() async {}
}

//
//  ConversationListExportTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import UIKit
import XCTest
@testable import openclient_llm

@MainActor
final class ConversationListExportTests: XCTestCase {
    /// SwiftUI builds a row's context menu with the row, not when the menu opens, so whatever the
    /// menu's builder does happens for every row that is drawn.
    func test_rowRender_writesNoExport() async throws {
        // Given
        let title = "Export probe \(UUID().uuidString)"
        let chat = Conversation(
            title: title,
            modelId: Conversation.agentModelID(for: "agent-1"),
            messages: [ChatMessage(role: .user, content: "Hello")]
        )
        let loadConversations = MockLoadConversationsUseCase()
        loadConversations.result = .success([chat])
        let viewModel = ConversationListViewModel(
            state: .loaded(.init(conversations: [chat], filteredConversations: [chat], hasLoadedFolders: true)),
            loadConversationsUseCase: loadConversations,
            fetchModelsUseCase: MockFetchModelsUseCase(),
            syncConversationsUseCase: MockSyncConversationsUseCase(),
            folderRepository: ListFolderStoreDouble(),
            a2aAgentStore: StubA2AAgentStore(),
            agentConversationRepository: MockConversationRepository()
        )
        var rowRenders = 0
        let list = ConversationListView(
            viewModel: viewModel,
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            a2aAgentName: { _ in
                rowRenders += 1
                return "Agent"
            }
        )
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: list)

        // When
        window.isHidden = false
        window.layoutIfNeeded()
        for _ in 0..<100 where rowRenders == 0 { try await Task.sleep(for: .milliseconds(50)) }
        window.layoutIfNeeded()
        window.isHidden = true

        // Then
        XCTAssertGreaterThan(rowRenders, 0, "The row was never drawn, so this test proved nothing.")
        let written = FileManager.default.enumerator(atPath: NSTemporaryDirectory())?
            .compactMap { $0 as? String }
            .filter { $0.contains(title) }
        XCTAssertEqual(written, [])
    }
}

//
//  ChatEmptyStateViewTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatEmptyStateViewTests: XCTestCase {
    private let starters = [
        ConversationStarter(icon: "lightbulb", text: "Explain a complex topic simply"),
        ConversationStarter(icon: "pencil.and.outline", text: "Write a creative story"),
    ]

    func test_emptyState_noCustomizationModel_showsNoticeWithoutGridOrRefresh() {
        let view = ChatEmptyStateView(
            selectedModel: LLMModel(id: "chat-model"),
            conversationStarters: starters,
            isCustomizationModelSet: false,
            onSuggestionTapped: { _ in },
            onRefreshStarters: {}
        )

        XCTAssertTrue(view.showsCustomizationNotice)
        XCTAssertFalse(view.showsStarterGrid)
        XCTAssertFalse(view.showsRefreshStarters)
    }

    func test_emptyState_customizationModelSet_showsAgentStarterGridAndRefresh() {
        let view = ChatEmptyStateView(
            selectedModel: nil,
            conversationStarters: starters,
            isAgentChat: true,
            isCustomizationModelSet: true,
            onSuggestionTapped: { _ in },
            onRefreshStarters: {}
        )

        XCTAssertFalse(view.showsCustomizationNotice)
        XCTAssertTrue(view.showsStarterGrid)
        XCTAssertTrue(view.showsRefreshStarters)
    }
}

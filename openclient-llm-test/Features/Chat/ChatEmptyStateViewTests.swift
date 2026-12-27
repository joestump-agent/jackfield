//
//  ChatEmptyStateViewTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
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

    func test_emptyState_customizationModelSet_showsStarterGridAndRefresh() {
        let view = ChatEmptyStateView(
            selectedModel: LLMModel(id: "chat-model"),
            conversationStarters: starters,
            isCustomizationModelSet: true,
            onSuggestionTapped: { _ in },
            onRefreshStarters: {}
        )

        XCTAssertFalse(view.showsCustomizationNotice)
        XCTAssertTrue(view.showsStarterGrid)
        XCTAssertTrue(view.showsRefreshStarters)
    }

    func test_emptyState_privateChat_hidesNoticeAndGrid() {
        let view = ChatEmptyStateView(
            selectedModel: LLMModel(id: "chat-model"),
            conversationStarters: starters,
            isPrivateChat: true,
            isCustomizationModelSet: false,
            onSuggestionTapped: { _ in },
            onRefreshStarters: {}
        )

        XCTAssertFalse(view.showsCustomizationNotice)
        XCTAssertFalse(view.showsStarterGrid)
        XCTAssertFalse(view.showsRefreshStarters)
    }

    func test_emptyState_agentChatWithModel_hidesNoticeAndShowsGrid() {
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

    func test_emptyState_rendered_modelChatWithoutCustomizationModel_rendersNoticeBody() {
        let view = ChatEmptyStateView(
            selectedModel: LLMModel(id: "chat-model"),
            conversationStarters: starters,
            isCustomizationModelSet: false,
            onSuggestionTapped: { _ in },
            onRefreshStarters: {},
            onCustomizationSettingsTapped: {}
        )

        assertRenders(view)
    }

    func test_emptyState_rendered_privateChat_rendersLockedBody() {
        let view = ChatEmptyStateView(
            selectedModel: LLMModel(id: "chat-model"),
            conversationStarters: starters,
            isPrivateChat: true,
            isCustomizationModelSet: false,
            onSuggestionTapped: { _ in },
            onRefreshStarters: {},
            onCustomizationSettingsTapped: {}
        )

        assertRenders(view)
    }

    func test_emptyState_rendered_agentChat_rendersBody() {
        let view = ChatEmptyStateView(
            selectedModel: nil,
            conversationStarters: starters,
            isAgentChat: true,
            isCustomizationModelSet: false,
            onSuggestionTapped: { _ in },
            onRefreshStarters: {},
            onCustomizationSettingsTapped: {}
        )

        assertRenders(view)
    }

    private func assertRenders<V: View>(_ view: V, file: StaticString = #filePath, line: UInt = #line) {
        let renderer = ImageRenderer(content: view.frame(width: 390, height: 640))
        renderer.scale = 2
        let image = renderer.uiImage
        XCTAssertNotNil(image, "The empty state should render without errors.", file: file, line: line)
        XCTAssertEqual(image?.size.width ?? 0, 390, file: file, line: line)
    }
}

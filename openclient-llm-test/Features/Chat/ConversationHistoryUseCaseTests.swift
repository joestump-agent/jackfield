//
//  ConversationHistoryUseCaseTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ConversationHistoryUseCaseTests: XCTestCase {
    // MARK: - Tests — list

    func test_listConversations_ordersByMostRecentAndExcludesHiddenMessages() async throws {
        // Given
        let older = conversation(title: "Older", updatedAt: Date(timeIntervalSince1970: 1), messages: [
            message(.user, "Question"), message(.system, "Secret system prompt"), message(.tool, "Tool output")
        ])
        let newer = conversation(title: "Newer", updatedAt: Date(timeIntervalSince1970: 2))
        let sut = makeSut(conversations: [older, newer])

        // When
        let page = try await sut.listConversations(limit: 10, offset: 0)

        // Then
        XCTAssertEqual(page.summaries.map(\.title), ["Newer", "Older"])
        XCTAssertEqual(page.summaries.last?.messageCount, 1)
        XCTAssertEqual(page.total, 2)
        XCTAssertFalse(page.hasMore)
    }

    func test_listConversations_pageBeyondTotal_isEmpty() async throws {
        // Given
        let sut = makeSut(conversations: [conversation(title: "Only")])

        // When
        let page = try await sut.listConversations(limit: 5, offset: 5)

        // Then
        XCTAssertTrue(page.summaries.isEmpty)
        XCTAssertEqual(page.total, 1)
        XCTAssertFalse(page.hasMore)
    }

    // MARK: - Tests — search

    func test_searchConversations_matchesTitlesCaseInsensitivelyWithoutSnippet() async throws {
        // Given
        let sut = makeSut(conversations: [conversation(title: "TRIP Plans")])

        // When
        let page = try await sut.searchConversations(query: "trip", limit: 10, offset: 0)

        // Then
        XCTAssertEqual(page.total, 1)
        XCTAssertTrue(page.matchSnippets.isEmpty)
    }

    func test_searchConversations_matchesUserMessagesOnly() async throws {
        // Given
        let sut = makeSut(conversations: [
            conversation(title: "A", messages: [message(.user, "Can the plumber come on Tuesday?")]),
            conversation(title: "B", messages: [message(.assistant, "The plumber is booked.")])
        ])

        // When
        let page = try await sut.searchConversations(query: "plumber", limit: 10, offset: 0)

        // Then
        XCTAssertEqual(page.summaries.map(\.title), ["A"])
        XCTAssertEqual(page.matchSnippets[try XCTUnwrap(page.summaries.first?.id)], "Can the plumber come on Tuesday?")
    }

    func test_searchConversations_blankQuery_returnsNothing() async throws {
        // Given
        let loadUseCase = MockLoadConversationsUseCase()
        loadUseCase.result = .success([conversation(title: "A")])
        let sut = ConversationHistoryUseCase(loadConversationsUseCase: loadUseCase)

        // When
        let page = try await sut.searchConversations(query: "   ", limit: 10, offset: 0)

        // Then
        XCTAssertEqual(page.total, 0)
        XCTAssertEqual(loadUseCase.executeLocallyCallCount, 0)
    }

    // MARK: - Tests — messages

    func test_messages_returnsUserAndAssistantTextPages() async throws {
        // Given
        let conversation = conversation(title: "Chat", messages: [
            message(.user, "First"), message(.assistant, "Second"), message(.user, "Third")
        ])
        let sut = makeSut(conversations: [conversation])

        // When
        let secondPage = try await sut.messages(conversationID: conversation.id, limit: 2, offset: 2)

        // Then
        let page = try XCTUnwrap(secondPage)
        XCTAssertEqual(page.messages.map(\.content), ["Third"])
        XCTAssertEqual(page.total, 3)
        XCTAssertFalse(page.hasMore)
    }

    func test_messages_unknownConversation_returnsNil() async throws {
        // Given
        let sut = makeSut(conversations: [conversation(title: "Chat")])

        // When / Then
        let page = try await sut.messages(conversationID: UUID(), limit: 10, offset: 0)
        XCTAssertNil(page)
    }
}

private extension ConversationHistoryUseCaseTests {
    func makeSut(conversations: [Conversation]) -> ConversationHistoryUseCase {
        let loadUseCase = MockLoadConversationsUseCase()
        loadUseCase.result = .success(conversations)
        return ConversationHistoryUseCase(loadConversationsUseCase: loadUseCase)
    }

    func conversation(
        title: String,
        updatedAt: Date = Date(timeIntervalSince1970: 1),
        messages: [ChatMessage] = []
    ) -> Conversation {
        Conversation(title: title, modelId: "model", messages: messages, updatedAt: updatedAt)
    }

    func message(_ role: ChatMessage.Role, _ content: String) -> ChatMessage {
        ChatMessage(role: role, content: content)
    }
}

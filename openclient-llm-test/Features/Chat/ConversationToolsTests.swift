//
//  ConversationToolsTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ConversationToolsTests: XCTestCase {
    // MARK: - Properties

    private var useCase: MockConversationHistoryUseCase!
    private var listTool: ListConversationsTool!
    private var searchTool: SearchConversationsTool!
    private var getTool: GetConversationTool!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        useCase = MockConversationHistoryUseCase()
        listTool = ListConversationsTool(conversationHistoryUseCase: useCase)
        searchTool = SearchConversationsTool(conversationHistoryUseCase: useCase)
        getTool = GetConversationTool(conversationHistoryUseCase: useCase)
    }

    override func tearDown() async throws {
        useCase = nil
        listTool = nil
        searchTool = nil
        getTool = nil
        try await super.tearDown()
    }

    // MARK: - Tests — definitions

    func test_definition_usesHarnessStyleNames() {
        XCTAssertEqual(listTool.definition.function.name, "list_conversations")
        XCTAssertEqual(searchTool.definition.function.name, "search_conversations")
        XCTAssertEqual(getTool.definition.function.name, "get_conversation")
        XCTAssertNotNil(BuiltInTool(rawValue: "get_conversation"))
    }

    // MARK: - Tests — list_conversations

    func test_execute_list_defaultsToTwentyNewestAndFormatsEntries() async throws {
        // Given
        let conversationID = UUID()
        useCase.listResult = .success(page(summaries: [
            summary(id: conversationID, title: "Trip plans", messageCount: 4, tagNames: ["travel"], isPinned: true)
        ], total: 1))

        // When
        let result = try await listTool.execute(arguments: "{}")

        // Then
        XCTAssertEqual(useCase.listRequests.first?.limit, ConversationHistoryUseCase.defaultLimit)
        XCTAssertEqual(useCase.listRequests.first?.offset, 0)
        XCTAssertTrue(result.text.contains("1 conversation(s) found"))
        XCTAssertTrue(result.text.contains("[\(conversationID.uuidString)] Trip plans"))
        XCTAssertTrue(result.text.contains("4 messages, pinned, tags: travel"))
    }

    func test_execute_list_noConversations_returnsEmptyMessage() async throws {
        // When
        let result = try await listTool.execute(arguments: #"{"limit":5,"offset":10}"#)

        // Then
        XCTAssertEqual(result.text, "No saved conversations.")
        XCTAssertEqual(useCase.listRequests.first?.limit, 5)
        XCTAssertEqual(useCase.listRequests.first?.offset, 10)
    }

    // MARK: - Tests — search_conversations

    func test_execute_search_passesQueryAndShowsMatchSnippet() async throws {
        // Given
        let conversationID = UUID()
        useCase.searchResult = .success(page(summaries: [
            summary(id: conversationID, title: "Weekly notes")
        ], matchSnippets: [conversationID: "the plumber visit on Tuesday"], total: 3))

        // When
        let result = try await searchTool.execute(arguments: #"{"query":"plumber"}"#)

        // Then
        XCTAssertEqual(useCase.searchRequests.first?.query, "plumber")
        XCTAssertTrue(result.text.contains("3 conversation(s) found"))
        XCTAssertTrue(result.text.contains("Match: the plumber visit on Tuesday"))
    }

    func test_execute_search_missingQuery_doesNotReadConversations() async throws {
        // When
        let result = try await searchTool.execute(arguments: #"{"limit":3}"#)

        // Then
        XCTAssertTrue(useCase.searchRequests.isEmpty)
        XCTAssertTrue(result.text.contains("No search query"))
    }

    func test_execute_search_invalidJSON_returnsInvalidArguments() async throws {
        // When
        let result = try await searchTool.execute(arguments: "not json")

        // Then
        XCTAssertEqual(result.text, ConversationToolSupport.invalidArgumentsMessage)
    }

    // MARK: - Tests — get_conversation

    func test_execute_get_returnsVisibleMessagesAndNextOffset() async throws {
        // Given
        let conversationID = UUID()
        let timestamp = Date(timeIntervalSince1970: 0)
        useCase.messagesResult = .success(ConversationMessagesPage(
            conversationId: conversationID,
            title: "Weekly notes",
            messages: [
                ConversationMessageRecord(role: .user, content: "Hello", timestamp: timestamp),
                ConversationMessageRecord(role: .assistant, content: "Hi there", timestamp: timestamp)
            ],
            total: 5, offset: 0, hasMore: true
        ))

        // When
        let result = try await getTool.execute(
            arguments: #"{"conversation_id":"\#(conversationID.uuidString)","limit":2}"#
        )

        // Then
        XCTAssertEqual(useCase.messagesRequests.first?.conversationID, conversationID)
        XCTAssertEqual(useCase.messagesRequests.first?.limit, 2)
        XCTAssertTrue(result.text.contains("Conversation: Weekly notes"))
        XCTAssertTrue(result.text.contains("[1] User ("))
        XCTAssertTrue(result.text.contains("Hi there"))
        XCTAssertTrue(result.text.contains("with offset 2"))
    }

    func test_execute_get_unknownConversation_asksToListFirst() async throws {
        // When
        let result = try await getTool.execute(
            arguments: #"{"conversation_id":"\#(UUID().uuidString)"}"#
        )

        // Then
        XCTAssertTrue(result.text.contains("No saved conversation has that ID"))
    }

    func test_execute_get_invalidID_doesNotReadConversations() async throws {
        // When
        let result = try await getTool.execute(arguments: #"{"conversation_id":"nope"}"#)

        // Then
        XCTAssertTrue(useCase.messagesRequests.isEmpty)
        XCTAssertEqual(result.text, ConversationToolSupport.invalidArgumentsMessage)
    }
}

private extension ConversationToolsTests {
    func page(
        summaries: [ConversationSummary], matchSnippets: [UUID: String] = [:], total: Int
    ) -> ConversationHistoryPage {
        ConversationHistoryPage(
            summaries: summaries, matchSnippets: matchSnippets, total: total, offset: 0, hasMore: false
        )
    }

    func summary(
        id: UUID, title: String, messageCount: Int = 2, tagNames: [String] = [], isPinned: Bool = false
    ) -> ConversationSummary {
        ConversationSummary(
            id: id, title: title, updatedAt: Date(), messageCount: messageCount, tagNames: tagNames, isPinned: isPinned
        )
    }
}

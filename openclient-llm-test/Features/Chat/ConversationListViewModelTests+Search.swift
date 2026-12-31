//
//  ConversationListViewModelTests+Search.swift
//  openclient-llm
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

extension ConversationListViewModelTests {
    // MARK: - Tests — searchChanged with a tag term

    func test_send_searchChanged_withTagTerm_listsChatsCarryingTheTag() async throws {
        // Given
        let conversations = [
            Conversation(title: "Invoice", modelId: "gpt-4", tags: [.init(name: "Work", color: .blue)]),
            Conversation(title: "Holiday", modelId: "gpt-4", tags: [.init(name: "Home", color: .green)]),
            Conversation(title: "Untagged", modelId: "gpt-4")
        ]
        try await load(conversations)

        // When
        sut.send(.searchChanged("#work"))
        await sut.searchTask?.value

        // Then
        XCTAssertEqual(loadedTitles, ["Invoice"])
    }

    func test_send_searchChanged_withTagTermAndText_matchesBoth() async throws {
        // Given
        let work = ConversationTag(name: "Work", color: .blue)
        let conversations = [
            Conversation(title: "Invoice", modelId: "gpt-4", tags: [work]),
            Conversation(title: "Standup", modelId: "gpt-4", tags: [work])
        ]
        try await load(conversations)

        // When
        sut.send(.searchChanged("invoice #Work"))
        await sut.searchTask?.value

        // Then
        XCTAssertEqual(loadedTitles, ["Invoice"])
    }

    func test_send_searchChanged_withQuotedTagTerm_matchesNameWithSpaces() async throws {
        // Given
        let conversations = [
            Conversation(title: "Review", modelId: "gpt-4", tags: [.init(name: "Interface review", color: .orange)]),
            Conversation(title: "Other", modelId: "gpt-4", tags: [.init(name: "Interface", color: .orange)])
        ]
        try await load(conversations)

        // When
        sut.send(.searchChanged("#\"Interface review\""))
        await sut.searchTask?.value

        // Then
        XCTAssertEqual(loadedTitles, ["Review"])
    }

    func test_send_searchChanged_withTwoTagTerms_listsChatsCarryingBoth() async throws {
        // Given
        let work = ConversationTag(name: "Work", color: .blue)
        let urgent = ConversationTag(name: "Urgent", color: .red)
        let conversations = [
            Conversation(title: "Both", modelId: "gpt-4", tags: [work, urgent]),
            Conversation(title: "Work only", modelId: "gpt-4", tags: [work])
        ]
        try await load(conversations)

        // When
        sut.send(.searchChanged("#Work #Urgent"))
        await sut.searchTask?.value

        // Then
        XCTAssertEqual(loadedTitles, ["Both"])
    }

    func test_send_searchChanged_withHashInsideAWord_isText() async throws {
        // Given
        let conversations = [
            Conversation(title: "C# notes", modelId: "gpt-4", tags: [.init(name: "notes", color: .blue)])
        ]
        try await load(conversations)

        // When
        sut.send(.searchChanged("C#"))
        await sut.searchTask?.value

        // Then
        XCTAssertEqual(loadedTitles, ["C# notes"])
    }

    func test_send_searchChanged_withLoneHash_showsAll() async throws {
        // Given
        let conversations = [
            Conversation(title: "Plain", modelId: "gpt-4", tags: [.init(name: "notes", color: .blue)])
        ]
        try await load(conversations)

        // When
        sut.send(.searchChanged("#"))
        await sut.searchTask?.value

        // Then
        XCTAssertEqual(loadedTitles, ["Plain"])
    }

    // MARK: - Tests — ConversationSearchQuery

    func test_init_plainQuery_normalizesWhitespaceAndCase() {
        XCTAssertEqual(
            ConversationSearchQuery("  Swift  Views "), ConversationSearchQuery(text: "swift views", tagNames: [])
        )
    }

    func test_init_tagTerms_splitsTextAndTags() {
        XCTAssertEqual(
            ConversationSearchQuery("invoice #Work #\"Interface review\" urgent"),
            ConversationSearchQuery(text: "invoice urgent", tagNames: ["Work", "Interface review"])
        )
    }

    func test_init_unterminatedQuotedTag_readsToEnd() {
        XCTAssertEqual(ConversationSearchQuery("#\"Inter"), ConversationSearchQuery(text: "", tagNames: ["Inter"]))
    }

    func test_forTagNamed_withoutSpaces_hashesTheName() {
        XCTAssertEqual(ConversationSearchQuery.forTag(named: "Work"), "#Work")
    }

    func test_forTagNamed_withSpaces_quotesTheName() {
        XCTAssertEqual(ConversationSearchQuery.forTag(named: "Interface review"), "#\"Interface review\"")
    }

    func test_forTagNamed_roundTripsThroughTheQuery() {
        // Given
        let query = ConversationSearchQuery.forTag(named: "Interface review")

        // Then
        XCTAssertEqual(ConversationSearchQuery(query).tagNames, ["Interface review"])
    }

    // MARK: - Helpers

    private func load(_ conversations: [Conversation]) async throws {
        mockLoadConversations.result = .success(conversations)
        mockFetchModels.result = .success([])
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))
    }

    private var loadedTitles: [String] {
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return []
        }
        return loadedState.filteredConversations.map(\.title)
    }
}

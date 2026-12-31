//
//  ConversationListSearchTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The order searches run and end in, with each search held until the test lets it end.
@MainActor
final class ConversationListSearchTests: XCTestCase {
    // MARK: - Properties

    private let chats = [
        Conversation(title: "Launch plan", modelId: "gpt-5"),
        Conversation(title: "Holiday", modelId: "gpt-5", messages: [.init(role: .user, content: "Pack the TENT")]),
        Conversation(title: "Notes", modelId: "gpt-5", tags: [.init(name: "Work", color: .blue)])
    ]

    // MARK: - Tests — ordering

    func test_slowSearchForAnOldQuery_neverReplacesTheResultsOfANewerOne() async {
        // Given: a search for "plan" that is still reading.
        let searches = HeldSearches()
        let sut = makeSut(searches)
        sut.send(.searchChanged("plan"))
        let oldSearch = sut.searchTask
        await searches.waitUntilHeld("plan")

        // When: "tent" is typed and found, and only then the first search ends.
        sut.send(.searchChanged("tent"))
        let newSearch = sut.searchTask
        await searches.waitUntilHeld("tent")
        await searches.finish("tent", with: [chats[1].id])
        await newSearch?.value
        await searches.finish("plan", with: [chats[0].id])
        await oldSearch?.value

        // Then
        XCTAssertEqual(sut.filteredConversations.map(\.title), ["Holiday"])
        XCTAssertEqual(sut.searchQuery, "tent")
    }

    func test_clearedSearch_showsEveryChatAtOnce_andStaysCleared() async {
        // Given
        let searches = HeldSearches()
        let sut = makeSut(searches)
        sut.send(.searchChanged("plan"))
        let search = sut.searchTask
        await searches.waitUntilHeld("plan")

        // When
        sut.send(.searchChanged(""))
        XCTAssertEqual(sut.filteredConversations.count, chats.count)
        await searches.finish("plan", with: [chats[0].id])
        await search?.value

        // Then
        XCTAssertEqual(sut.filteredConversations.count, chats.count)
        XCTAssertEqual(sut.searchQuery, "")
    }

    func test_whileASearchRuns_theListKeepsTheLastResults() async {
        // Given
        let searches = HeldSearches()
        let sut = makeSut(searches)

        // When
        sut.send(.searchChanged("plan"))
        let search = sut.searchTask
        await searches.waitUntilHeld("plan")

        // Then
        XCTAssertEqual(sut.filteredConversations.count, chats.count)
        XCTAssertEqual(sut.searchQuery, "")
        await searches.finish("plan", with: [chats[0].id])
        await search?.value
        XCTAssertEqual(sut.filteredConversations.map(\.title), ["Launch plan"])
        XCTAssertEqual(sut.searchQuery, "plan")
    }

    func test_quickTyping_searchesOnlyForWhatWasTypedLast() async {
        // Given
        let searches = HeldSearches()
        let sut = makeSut(searches, searchDelay: .milliseconds(50))

        // When
        for text in ["t", "te", "ten", "tent"] { sut.send(.searchChanged(text)) }
        let search = sut.searchTask
        await searches.waitUntilHeld("tent")
        await searches.finish("tent", with: [chats[1].id])
        await search?.value

        // Then
        let started = await searches.started
        XCTAssertEqual(started, ["tent"])
        XCTAssertEqual(sut.filteredConversations.map(\.title), ["Holiday"])
    }

    func test_scopeAndTagChanges_reuseTheResults() async {
        // Given
        let searches = HeldSearches()
        let sut = makeSut(searches)
        sut.send(.searchChanged("work"))
        let search = sut.searchTask
        await searches.waitUntilHeld("work")
        await searches.finish("work", with: [chats[0].id, chats[2].id])
        await search?.value

        // When
        sut.send(.tagFilterChanged("Work"))

        // Then
        XCTAssertEqual(sut.filteredConversations.map(\.title), ["Notes"])
        let started = await searches.started
        XCTAssertEqual(started, ["work"])
    }

    // MARK: - Tests — ConversationTextSearch

    func test_matches_runsOffTheMainThread_inOrder() async throws {
        // When
        let found = try await ConversationTextSearch.matches(in: chats) { chat in
            (title: chat.title, isOnMainThread: Thread.isMainThread)
        }

        // Then
        XCTAssertEqual(found.map(\.title), ["Launch plan", "Holiday", "Notes"])
        XCTAssertEqual(found.map(\.isOnMainThread), [false, false, false])
    }

    func test_matches_cancelled_stopsReading() async {
        // Given
        let chats = chats
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ConversationTextSearch.matches(in: chats) { $0.title }
        }

        // When
        let result = await search.result

        // Then
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
    }

    func test_matchingIDs_ignoresCaseInTitlesMessagesAndTags() async throws {
        for (text, title) in [("LAUNCH", "Launch plan"), ("the tent", "Holiday"), ("#work", "Notes")] {
            let ids = try await ConversationSearchQuery(text).matchingIDs(in: chats)
            XCTAssertEqual(chats.filter { ids.contains($0.id) }.map(\.title), [title], text)
        }
    }
}

// MARK: - Private

private extension ConversationListSearchTests {
    func makeSut(_ searches: HeldSearches, searchDelay: Duration = .zero) -> ConversationListViewModel {
        ConversationListViewModel(
            state: .loaded(.init(conversations: chats, filteredConversations: chats)),
            settingsManager: MockSettingsManager(),
            folderRepository: ListFolderStoreDouble(),
            a2aAgentStore: StubA2AAgentStore(),
            searchDelay: searchDelay,
            findMatches: { query, _ in await searches.find(query.text) }
        )
    }
}

/// Searches that end when the test says so, and that ignore being cancelled.
private actor HeldSearches {
    private(set) var started: [String] = []
    private var held: [String: CheckedContinuation<Set<UUID>, Never>] = [:]
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]

    func find(_ text: String) async -> Set<UUID> {
        started.append(text)
        return await withCheckedContinuation { continuation in
            held[text] = continuation
            waiters.removeValue(forKey: text)?.resume()
        }
    }

    func waitUntilHeld(_ text: String) async {
        guard held[text] == nil else { return }
        await withCheckedContinuation { waiters[text] = $0 }
    }

    func finish(_ text: String, with ids: Set<UUID>) {
        held.removeValue(forKey: text)?.resume(returning: ids)
    }
}

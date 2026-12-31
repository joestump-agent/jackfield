//
//  ConversationListViewModelTests+Observation.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// What a change to the history reaches. A view that reads one part of it isn't run for the others.
extension ConversationListViewModelTests {
    func test_send_searchChanged_leavesReadersOfTheChatsAlone() async {
        // Given
        let chats = [Conversation(title: "Plan", modelId: "gpt-5"), Conversation(title: "Notes", modelId: "gpt-5")]
        sut = makeViewModel(state: .loaded(.init(conversations: chats, filteredConversations: chats)))
        let chatsRead = changes { _ = $0.conversations }
        let resultsRead = changes { _ = $0.filteredConversations }

        // When
        sut.send(.searchChanged("plan"))
        await sut.searchTask?.value

        // Then
        XCTAssertFalse(chatsRead.changed)
        XCTAssertTrue(resultsRead.changed)
    }

    func test_reloadConversations_leavesReadersOfIsLoadedAlone() async {
        // Given
        sut = makeViewModel(state: .loaded(.init(conversations: [Conversation(modelId: "gpt-5")])))
        mockLoadConversations.result = .success([Conversation(title: "New", modelId: "gpt-5")])
        let loadRead = changes { _ = $0.isLoaded }

        // When
        await sut.reloadConversations()

        // Then
        XCTAssertEqual(sut.conversations.map(\.title), ["New"])
        XCTAssertFalse(loadRead.changed)
    }

    // MARK: - Helpers

    private final class ChangeFlag: @unchecked Sendable {
        // Written by the observation callback, which runs where the property changes: the main actor.
        var changed = false
    }

    private func changes(to read: (ConversationListViewModel) -> Void) -> ChangeFlag {
        let flag = ChangeFlag()
        withObservationTracking { read(sut) } onChange: { flag.changed = true }
        return flag
    }
}

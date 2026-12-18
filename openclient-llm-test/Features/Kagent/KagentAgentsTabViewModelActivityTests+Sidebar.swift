//
//  KagentAgentsTabViewModelActivityTests+Sidebar.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The count of running and waiting sessions the Mac sidebar shows, and the watching that keeps
/// it fresh while the Agents tab's own views are away.
@MainActor
extension KagentAgentsTabViewModelActivityTests {
    // MARK: - Tests

    func test_activeSessionCount_countsWhatWaitsAndRuns_acrossEveryAgent() async {
        // Given: one agent waits, another has two runs going, and a third has nothing.
        let agents = Self.agents + [
            KagentAgentSummary(id: "default/coder", namespace: "default", name: "Coder")
        ]
        let repository = ScriptedKagentRepository()
        repository.willList(agents: agents)
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "session-1", state: .inputRequired)],
            for: Self.agents[0].id
        )
        repository.willReport(
            activeSessions: [
                KagentActiveSession(sessionID: "session-2", state: .working),
                KagentActiveSession(sessionID: "session-3", state: .submitted)
            ],
            for: Self.agents[1].id
        )
        let sut = makeSUT(repository: repository)
        XCTAssertEqual(sut.activeSessionCount, 0)

        // When
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count == agents.count }
        await sut.settleActiveSessions()

        // Then
        XCTAssertEqual(sut.activeSessionCount, 3)

        // When: the waiting agent is answered and its run ends.
        repository.willReport(activeSessions: [], for: Self.agents[0].id)
        await sut.refresh()

        // Then
        XCTAssertEqual(sut.activeSessionCount, 2)
        sut.send(.viewDisappeared)
    }

    func test_activeSessionCount_countsTheTurnAChatStreamsHere() async {
        // Given: the server names nothing, and the tab's chat is streaming a turn.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let repository = makeTabRepository()
        let sut = makeSUT(repository: repository, chatRepository: chatRepository)
        await appearsAndSettle(sut, repository: repository)
        let chat = sut.chat(for: session, agent: Self.agents[0])
        XCTAssertEqual(sut.activeSessionCount, 0)

        // When
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID != nil }

        // Then
        XCTAssertEqual(sut.activeSessionCount, 1)
        sut.send(.viewDisappeared)
    }

    func test_send_sidebarWatching_loadsAndReads_beforeTheTabIsEverShown() async {
        // Given: the Mac sidebar counts what is running while the Agents tab is not shown.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "session-1", state: .working)], for: Self.agents[0].id
        )
        let sut = makeSUT(repository: repository)

        // When
        sut.send(.sidebarWatching(true))

        // Then: the list is read for it, what is running is read, and the beat goes on.
        await waitUntil { sut.state == .loaded(Self.agents) }
        await sut.settleActiveSessions()
        XCTAssertEqual(sut.activeSessionCount, 1)
        XCTAssertTrue(sut.isPollingActiveSessions)
        XCTAssertEqual(Set(repository.recordedActiveSessionAgentIDs), Set(Self.agents.map(\.id)))
    }

    func test_send_sidebarWatching_keepsTheBeatGoing_whenTheTabGoesAway() async {
        // Given: a short beat, a tab that was shown, and a sidebar counting what is running.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository, activeSessionsInterval: .milliseconds(20))
        sut.send(.sidebarWatching(true))
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count >= 2 * Self.agents.count }

        // When
        sut.send(.viewDisappeared)
        let readsWhenLeft = repository.recordedActiveSessionAgentIDs.count

        // Then: the beat goes on for the sidebar, and its read settles before the stop, so no ask
        // it had begun is still landing.
        XCTAssertTrue(sut.isPollingActiveSessions)
        await waitUntil {
            repository.recordedActiveSessionAgentIDs.count >= readsWhenLeft + Self.agents.count
        }

        // When the sidebar stops counting and the tab is still away.
        sut.send(.sidebarWatching(false))
        let readsWhenUnwatched = repository.recordedActiveSessionAgentIDs.count

        // Then: nothing shows what is running, so nothing is asked.
        XCTAssertFalse(sut.isPollingActiveSessions)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs.count, readsWhenUnwatched)
    }

    func test_send_sidebarWatching_listLandingWhileTheSceneIsInBackground_startsNoBeat() async {
        // Given: the sidebar counts what is running, and the app leaves before the list lands.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository, activeSessionsInterval: .milliseconds(20))
        sut.send(.sidebarWatching(true))

        // When
        sut.send(.sceneEnteredBackground)
        await waitUntil { sut.state == .loaded(Self.agents) }

        // Then: the list that landed in the background starts no beat, and nothing is asked.
        XCTAssertFalse(sut.isPollingActiveSessions)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(sut.isPollingActiveSessions)
        XCTAssertTrue(repository.recordedActiveSessionAgentIDs.isEmpty)
    }

    func test_send_sceneBecameActive_twiceBeforeAReadRuns_onlyTheLastReadAsks() async {
        // Given: a tab whose list and answer have settled.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository)
        await appearsAndSettle(sut, repository: repository)
        let readsBefore = repository.recordedActiveSessionAgentIDs.count

        // When: the app comes back twice before either read has run, so the first is cancelled unread.
        sut.send(.sceneBecameActive)
        sut.send(.sceneBecameActive)
        await sut.settleActiveSessions()

        // Then: the cancelled read went out to no agent.
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs.count, readsBefore + Self.agents.count)
        sut.send(.viewDisappeared)
    }

    func test_send_sidebarWatching_whileTheSceneIsInBackground_asksNothing() async {
        // Given: a sidebar counting what is running in an app that left the foreground.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository, activeSessionsInterval: .milliseconds(20))
        sut.send(.sidebarWatching(true))
        sut.send(.sceneEnteredBackground)
        let readsWhenAway = repository.recordedActiveSessionAgentIDs.count
        XCTAssertFalse(sut.isPollingActiveSessions)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs.count, readsWhenAway)

        // When the app comes back.
        sut.send(.sceneBecameActive)

        // Then
        XCTAssertTrue(sut.isPollingActiveSessions)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count > readsWhenAway }
        sut.send(.sidebarWatching(false))
    }
}

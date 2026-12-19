//
//  KagentAgentsTabViewModelActivityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The tab's answer about which sessions are running or waiting: when it is read, how long the
/// beat keeps it fresh, what a failed read leaves behind, and how the chats this device holds count
/// before the server's answer does. `KagentAgentsTabViewModelActivityTests+Sidebar` covers the
/// count the Mac sidebar shows.
@MainActor
final class KagentAgentsTabViewModelActivityTests: XCTestCase {
    // MARK: - Tests

    func test_send_viewAppeared_afterTheListArrives_asksEveryAgentAndShowsWhatItSaid() async {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "session-1", state: .working)], for: Self.agents[0].id
        )
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "session-2", state: .inputRequired)],
            for: Self.agents[1].id
        )
        let sut = makeSUT(repository: repository)

        // When
        sut.send(.viewAppeared)

        // Then: what the server said about each agent is what the tab shows.
        await waitUntil { sut.activity(agentID: Self.agents[0].id, session: "session-1") != nil }
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: "session-1"),
            KagentActiveSession(sessionID: "session-1", state: .working)
        )
        XCTAssertTrue(sut.activity(agentID: Self.agents[0].id, session: "session-1")?.isRunning ?? false)
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[1].id, session: "session-2")?.state, .inputRequired
        )
        XCTAssertTrue(sut.activity(agentID: Self.agents[1].id, session: "session-2")?.isWaitingForAnswer ?? false)
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: "session-3"))
        XCTAssertEqual(Set(repository.recordedActiveSessionAgentIDs), Set(Self.agents.map(\.id)))
    }

    func test_send_viewAppeared_whenTheListIsAlreadyLoaded_readsWhatIsRunningAgain() async {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository)
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count == Self.agents.count }

        // When: the tab went away and came back.
        sut.send(.viewDisappeared)
        sut.send(.viewAppeared)

        // Then
        await waitUntil { repository.recordedActiveSessionAgentIDs.count == 2 * Self.agents.count }
        XCTAssertTrue(sut.isPollingActiveSessions)
    }

    func test_send_sceneBecameActive_readsWhatIsRunningAgain() async {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository)
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count == Self.agents.count }

        // When
        sut.send(.sceneBecameActive)

        // Then: coming back reads now rather than waiting out the beat.
        await waitUntil { repository.recordedActiveSessionAgentIDs.count == 2 * Self.agents.count }
    }

    func test_refresh_readsTheListAgain_andReturnsOnceBothHaveSettled() async {
        // Given: a tab whose list is on screen.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "session-1", state: .working)], for: Self.agents[0].id
        )
        let sut = makeSUT(repository: repository)
        await appearsAndSettle(sut, repository: repository)
        let readsBefore = repository.recordedActiveSessionAgentIDs.count

        // When
        await sut.refresh()

        // Then: the list was read again, the answer was read again, and both had settled.
        XCTAssertEqual(repository.recordedCalls.filter { $0 == "listAgents" }.count, 2)
        XCTAssertEqual(
            repository.recordedActiveSessionAgentIDs.count, readsBefore + Self.agents.count
        )
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: "session-1"),
            KagentActiveSession(sessionID: "session-1", state: .working)
        )
    }

    func test_send_viewAppeared_pollsWhileTheTabIsOnScreen_andStopsWhenItGoesAway() async {
        // Given: a beat short enough that two of its reads land within the test.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository, activeSessionsInterval: .milliseconds(20))

        // When
        sut.send(.viewAppeared)

        // Then: the beat reads again while the tab is on screen.
        await waitUntil { repository.recordedActiveSessionAgentIDs.count >= 2 * Self.agents.count }
        XCTAssertTrue(sut.isPollingActiveSessions)

        // When
        sut.send(.viewDisappeared)
        let readsWhenLeft = repository.recordedActiveSessionAgentIDs.count

        // Then: a beat that ignored the tab going away would have read again by now.
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs.count, readsWhenLeft)
        XCTAssertFalse(sut.isPollingActiveSessions)
    }

    func test_send_sceneEnteredBackground_stopsTheBeat_andWakingReadsAgain() async {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository, activeSessionsInterval: .milliseconds(20))
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count >= 2 * Self.agents.count }

        // When the app leaves the foreground.
        sut.send(.sceneEnteredBackground)
        let readsWhenAway = repository.recordedActiveSessionAgentIDs.count
        XCTAssertFalse(sut.isPollingActiveSessions)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs.count, readsWhenAway)

        // When it comes back.
        sut.send(.sceneBecameActive)
        XCTAssertTrue(sut.isPollingActiveSessions)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count > readsWhenAway }
    }

    func test_send_viewAppeared_whenSignedOut_startsNoBeat_andAsksNothing() async {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = makeSUT(repository: repository, isSignedIn: false)

        // When
        sut.send(.viewAppeared)
        for _ in 0..<20 { await Task.yield() }

        // Then
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs, [])
        XCTAssertFalse(sut.isPollingActiveSessions)
    }

    func test_send_sessionChanged_leavesTheEndedSessionsBehind_andReadsTheNewOnes() async {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "session-1", state: .working)], for: Self.agents[0].id
        )
        let sut = makeSUT(repository: repository)
        await appearsAndSettle(sut, repository: repository)

        // When
        sut.send(.sessionChanged)

        // Then: the answer of the session that ended is gone at once, and the new one is read.
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: "session-1"))

        // When the new session is read, the same scripted answer lands again.
        await sut.refresh()
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: "session-1"),
            KagentActiveSession(sessionID: "session-1", state: .working)
        )
        XCTAssertTrue(repository.recordedActiveSessionAgentIDs.count >= 2 * Self.agents.count)
    }

    func test_readActiveSessions_aSupersededReadStillInFlight_cannotWriteItsStaleAnswer() async {
        // Given: the server said a session was running, and a read of that answer is in flight.
        let running = [KagentActiveSession(sessionID: "session-1", state: .working)]
        let repository = makeTabRepository(named: [Self.agents[0].id: running])
        let sut = makeSUT(repository: repository)
        await appearsAndSettle(sut, repository: repository)
        repository.willHoldActiveSessions()
        let readsBefore = repository.recordedActiveSessionAgentIDs.count
        sut.send(.sceneBecameActive)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count == readsBefore + Self.agents.count }
        repository.willHoldOnlyActiveSessionsInFlight()

        // When: the server now says nothing is running, and a newer read lands first.
        repository.willReport(activeSessions: [], for: Self.agents[0].id)
        sut.send(.sceneBecameActive)
        await sut.settleActiveSessions()

        // When the superseded read lands with the answer it began with.
        await repository.releaseActiveSessions()
        try? await Task.sleep(for: .milliseconds(50))

        // Then: its stale answer does not bring the run back.
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: "session-1"))
    }

    func test_refresh_whenTheReadFails_keepsTheLastKnownAnswer() async {
        // Given: an agent whose session the server said was running.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "session-1", state: .working)], for: Self.agents[0].id
        )
        let sut = makeSUT(repository: repository)
        await appearsAndSettle(sut, repository: repository)

        // When: the next read fails for that agent.
        repository.willFailActiveSessions(agentID: Self.agents[0].id, with: .unavailable)
        await sut.refresh()

        // Then: the run is still shown, and the agent list it belongs to stays on screen.
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: "session-1"),
            KagentActiveSession(sessionID: "session-1", state: .working)
        )
        guard case .loaded(let agents) = sut.state else {
            return XCTFail("Expected the agent list to stay loaded")
        }
        XCTAssertEqual(agents, Self.agents)
        XCTAssertFalse(sut.isRefreshing)
    }

    func test_refresh_anAgentThatStopsReporting_losesItsMarks() async {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "session-1", state: .working)], for: Self.agents[0].id
        )
        let sut = makeSUT(repository: repository)
        await appearsAndSettle(sut, repository: repository)

        // When: the server answers that agent with nothing running.
        repository.willReport(activeSessions: [], for: Self.agents[0].id)
        await sut.refresh()

        // Then
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: "session-1"))
        XCTAssertEqual(sut.activity(agentID: Self.agents[0].id), [])
    }

    func test_readActiveSessions_asksOnlyABoundNumberOfAgentsAtOnce() async {
        // Given: more agents than the bound, whose reads a slow server holds.
        let agents = (1...6).map { index in
            KagentAgentSummary(id: "default/agent-\(index)", namespace: "default", name: "Agent \(index)")
        }
        let repository = ScriptedKagentRepository()
        repository.willList(agents: agents)
        repository.willHoldActiveSessions()
        let sut = makeSUT(repository: repository)

        // When
        sut.send(.viewAppeared)
        await waitUntil {
            repository.recordedActiveSessionAgentIDs.count == KagentAgentsTabViewModel.activeSessionsAgentLimit
        }

        // Then: the rest wait for one of the first to come back, however long the reads take.
        let askedWhileHeld = repository.recordedActiveSessionAgentIDs.count
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs.count, askedWhileHeld)
        XCTAssertEqual(
            repository.recordedPeakConcurrentActiveSessions, KagentAgentsTabViewModel.activeSessionsAgentLimit
        )

        // When the server answers, the rest are asked too.
        await repository.releaseActiveSessions()
        await waitUntil { repository.recordedActiveSessionAgentIDs.count == agents.count }
        XCTAssertEqual(
            repository.recordedPeakConcurrentActiveSessions, KagentAgentsTabViewModel.activeSessionsAgentLimit
        )

        // The beat the test started ends here rather than with the test.
        sut.send(.viewDisappeared)
    }

    func test_activity_aChatStreamingHere_isRunningBeforeTheServerSays() async {
        // Given: the server names nothing, and the tab's chat is streaming a turn.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let repository = makeTabRepository()
        let sut = makeSUT(repository: repository, chatRepository: chatRepository)
        await appearsAndSettle(sut, repository: repository)
        let chat = sut.chat(for: Self.agents[0])
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID != nil }

        // Then: the chat's own turn is what the tab shows, and it is added to the agent's list.
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: Self.sessionID),
            // The turn's task is named by its id, so a stop can cancel it.
            KagentActiveSession(sessionID: Self.sessionID, state: .working, taskIDs: ["task-1"])
        )
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id),
            [KagentActiveSession(sessionID: Self.sessionID, state: .working, taskIDs: ["task-1"])]
        )
    }

    func test_activity_aChatWaitingForAnAnswerHere_isWaitingBeforeTheServerSays() async {
        // Given: the server names nothing, and the tab's chat is parked on a question.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(events: [.taskStarted(id: "task-1"), .questionAsked(KagentTurnFixtures.request)])
        let repository = makeTabRepository()
        let sut = makeSUT(repository: repository, chatRepository: chatRepository)
        await appearsAndSettle(sut, repository: repository)
        let chat = sut.chat(for: Self.agents[0])
        chat.send(.draftChanged("Ask me"))
        chat.send(.sendTapped)
        await waitUntil { chat.isWaitingForAnswer }

        // Then
        let shown = sut.activity(agentID: Self.agents[0].id, session: Self.sessionID)
        XCTAssertEqual(shown, KagentActiveSession(sessionID: Self.sessionID, state: .inputRequired))
        XCTAssertTrue(shown?.isWaitingForAnswer ?? false)
        XCTAssertFalse(shown?.isRunning ?? true)
    }

    func test_activity_anIdleChat_andASessionItIsNotShowing_readTheServerAlone() async {
        // Given: the tab's chat sits on one session and the server names another.
        let repository = makeTabRepository(named: [
            Self.agents[0].id: [KagentActiveSession(sessionID: "session-7", state: .working)]
        ])
        let sut = makeSUT(repository: repository, chatRepository: ScriptedKagentRepository())
        await appearsAndSettle(sut, repository: repository)
        let chat = sut.chat(for: Self.agents[0])
        XCTAssertTrue(chat.blocks.isEmpty)

        // Then: the session the server named reads as running, and the chat's own idle session adds
        // nothing to the agent's list.
        XCTAssertTrue(sut.activity(agentID: Self.agents[0].id, session: "session-7")?.isRunning ?? false)
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
        XCTAssertEqual(sut.activity(agentID: Self.agents[0].id), [
            KagentActiveSession(sessionID: "session-7", state: .working)
        ])
    }

    // MARK: - Private

    static let agents = [
        KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer"),
        KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    ]

    static let sessionID = "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7"

    var session: KagentSessionSummary {
        KagentSessionSummary(
            id: Self.sessionID, agentID: Self.agents[0].id, name: "Drafting", state: .ready,
            updatedAt: nil, failureMessage: nil
        )
    }

    /// A tab repository that lists the two agents and answers that nothing is running.
    func makeTabRepository(
        named answers: [String: [KagentActiveSession]] = [:]
    ) -> ScriptedKagentRepository {
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        for agent in Self.agents {
            repository.willReport(activeSessions: answers[agent.id] ?? [], for: agent.id)
        }
        return repository
    }

    func makeSUT(
        repository: ScriptedKagentRepository,
        chatRepository: ScriptedKagentRepository? = nil,
        isSignedIn: Bool = true,
        activeSessionsInterval: Duration = KagentAgentsTabViewModel.defaultActiveSessionsInterval
    ) -> KagentAgentsTabViewModel {
        KagentAgentsTabViewModel(
            makeRepository: { repository },
            makeChat: { agent, _ in
                KagentChatViewModel(
                    agent: agent, session: self.session, repository: chatRepository ?? ScriptedKagentRepository(),
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    conversationRepository: MockConversationRepository(), isSignedIn: { true }
                )
            },
            isSignedIn: { isSignedIn }, signInID: { nil }, activeSessionsInterval: activeSessionsInterval,
            conversationRepository: MockConversationRepository(),
            connectivity: MockKagentConnectivityMonitor()
        )
    }

    /// Comes to the tab as its view does, and waits until that first read has settled, so a test
    /// asserts on what the tab published rather than on the asks it sent.
    func appearsAndSettle(
        _ sut: KagentAgentsTabViewModel, repository: ScriptedKagentRepository
    ) async {
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedActiveSessionAgentIDs.count == Self.agents.count }
        await sut.settleActiveSessions()
    }

    func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The view model did not reach the expected state", file: file, line: line)
    }
}

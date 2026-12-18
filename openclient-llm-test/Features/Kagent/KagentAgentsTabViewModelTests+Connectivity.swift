//
//  KagentAgentsTabViewModelTests+Connectivity.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How wake and network-path events reach the chats: the tab listens to a connectivity monitor
/// behind a protocol, hands each event to every open chat whether on screen or not, and each
/// chat catches up the way it does on return from the background. The monitor's own coalescing
/// of rapid path changes is covered by `KagentConnectivityManagerTests`.
@MainActor
extension KagentAgentsTabViewModelTests {
    // MARK: - Tests

    func test_connectivityMonitor_eventsReachEveryOpenChat_onScreenOrNot() async {
        // Given: a tab holding two agents' chats, neither of them showing.
        let monitor = MockKagentConnectivityMonitor()
        let firstRepository = Self.streamingRepository()
        let secondRepository = Self.streamingRepository()
        let sut = KagentAgentsTabViewModel(
            makeRepository: { ScriptedKagentRepository() },
            makeChat: { agent, session in
                Self.makeChat(
                    agent: agent, session: session ?? Self.session(for: agent.id),
                    repository: agent.id == Self.firstAgent.id ? firstRepository : secondRepository
                )
            },
            isSignedIn: { true },
            connectivity: monitor
        )
        let firstChat = sut.chat(for: Self.session(for: Self.firstAgent.id), agent: Self.firstAgent)
        let secondChat = sut.chat(for: Self.session(for: Self.secondAgent.id), agent: Self.secondAgent)
        await streamsTurn(firstChat, through: firstRepository)
        await streamsTurn(secondChat, through: secondRepository)

        // When the Mac wakes, after a sleep the scene never reported.
        monitor.wake()

        // Then: both chats re-attached their running turns, and neither stopped a run.
        await waitUntil { firstRepository.recordedSubscribedTaskIDs == ["task-9"] }
        await waitUntil { secondRepository.recordedSubscribedTaskIDs == ["task-9"] }
        XCTAssertTrue(firstRepository.isClientStreamCancelled)
        XCTAssertTrue(secondRepository.isClientStreamCancelled)
        XCTAssertEqual(firstRepository.recordedCancelledRuns, [])
        XCTAssertEqual(secondRepository.recordedCancelledRuns, [])
    }

    func test_connectivityMonitor_networkChange_idleChatsRunTheActivityCheck() async {
        // Given: a chat whose transcript is loaded and whose turn is idle.
        let monitor = MockKagentConnectivityMonitor()
        let repository = ScriptedKagentRepository()
        repository.willLoad(
            transcript: [
                .message(id: "user-1", role: .user, text: "Hello"),
                .message(id: "a", role: .agent, text: "Answered")
            ],
            for: Self.session(for: Self.firstAgent.id).id,
            lastActivityAt: Self.loadedAt
        )
        repository.willFindActivity(nil)
        let sut = KagentAgentsTabViewModel(
            makeRepository: { ScriptedKagentRepository() },
            makeChat: { agent, session in
                Self.makeChat(
                    agent: agent, session: session ?? Self.session(for: agent.id), repository: repository
                )
            },
            isSignedIn: { true },
            connectivity: monitor
        )
        let chat = sut.chat(for: Self.session(for: Self.firstAgent.id), agent: Self.firstAgent)
        chat.send(.viewAppeared)
        await waitUntil { chat.transcript == .loaded }

        // When a satisfied path moves to other interfaces, which moves no scene.
        monitor.networkPathChanged()

        // Then: the one cheap ask, for what is newer than the last thing the chat saw.
        await waitUntil { repository.recordedActivityChecks == [Self.loadedAt] }
        await settle()
        XCTAssertEqual(repository.recordedCalls, ["loadTranscript", "latestTaskStatus"])
    }

    func test_connectivityMonitor_streamingTurn_reattachesTheRunStillGoing() async {
        // Given: a chat streaming a turn whose task the server named, with its reply arriving.
        let monitor = MockKagentConnectivityMonitor()
        let repository = ScriptedKagentRepository()
        repository.willStream(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Partial and the rest")],
            keepingStreamOpen: true
        )
        let sut = KagentAgentsTabViewModel(
            makeRepository: { ScriptedKagentRepository() },
            makeChat: { agent, session in
                Self.makeChat(
                    agent: agent, session: session ?? Self.session(for: agent.id), repository: repository
                )
            },
            isSignedIn: { true },
            connectivity: monitor
        )
        let chat = sut.chat(for: Self.session(for: Self.firstAgent.id), agent: Self.firstAgent)
        await streamsTurn(chat, through: repository)

        // When
        monitor.networkPathChanged()
        await waitUntil { chat.phase == .streaming && chat.blocks.map(\.text) == ["Hello", "Partial and the rest"] }

        // Then: the connection the chat kept is replaced without stopping the run, and the
        // snapshot rebuilds the reply rather than adding to it.
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "subscribeToTurn"])
        XCTAssertEqual(chat.phase, .streaming)
    }

    func test_connectivityMonitor_whileTheSceneIsInBackground_chatsWaitForItsReturn() async {
        // Given: a chat streaming a turn, and the scene that has left the foreground.
        let monitor = MockKagentConnectivityMonitor()
        let repository = Self.streamingRepository()
        let sut = KagentAgentsTabViewModel(
            makeRepository: { ScriptedKagentRepository() },
            makeChat: { agent, session in
                Self.makeChat(
                    agent: agent, session: session ?? Self.session(for: agent.id), repository: repository
                )
            },
            isSignedIn: { true },
            connectivity: monitor
        )
        let chat = sut.chat(for: Self.session(for: Self.firstAgent.id), agent: Self.firstAgent)
        await streamsTurn(chat, through: repository)
        sut.send(.sceneEnteredBackground)

        // When
        monitor.wake()
        await settle()

        // Then: the backgrounded chat asks nothing; its scene's return runs the same catch-up.
        XCTAssertFalse(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])

        // When the scene comes back.
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Partial and the rest")],
            keepingStreamOpen: true
        )
        sut.send(.sceneBecameActive)
        await waitUntil { repository.recordedSubscribedTaskIDs == ["task-9"] }
    }

    func test_connectivityMonitor_networkChange_startsNoActivityBeat() async {
        // Given: a tab whose views are away and whose sidebar is not watching, so no beat runs.
        let monitor = MockKagentConnectivityMonitor()
        let repository = ScriptedKagentRepository()
        repository.willList(agents: [Self.firstAgent])
        let sut = KagentAgentsTabViewModel(
            makeRepository: { repository },
            makeChat: { agent, session in
                Self.makeChat(
                    agent: agent, session: session ?? Self.session(for: agent.id),
                    repository: ScriptedKagentRepository()
                )
            },
            isSignedIn: { true },
            connectivity: monitor
        )
        XCTAssertTrue(monitor.isWatching)
        XCTAssertFalse(sut.isPollingActiveSessions)

        // When
        monitor.networkPathChanged()
        await settle()

        // Then: the catch-up is the chats' business; the beat stays wherever the scene left it.
        XCTAssertFalse(sut.isPollingActiveSessions)
    }

    // MARK: - Private

    private static let firstAgent = KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer")
    private static let secondAgent = KagentAgentSummary(
        id: "team-support/support", namespace: "team-support", name: "Support"
    )
    private static let loadedAt = Date(timeIntervalSince1970: 1_000)

    private static func session(for agentID: String) -> KagentSessionSummary {
        let id = agentID == firstAgent.id
            ? "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7"
            : "8A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D"
        return KagentSessionSummary(
            id: id, agentID: agentID, name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    /// A chat with a session, over doubles so no test builds a client for a real server.
    private static func makeChat(
        agent: KagentAgentSummary, session: KagentSessionSummary?, repository: ScriptedKagentRepository
    ) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: repository,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            isSignedIn: { true }
        )
    }

    /// A repository whose turn streams and names its task, with a subscription ready to attach
    /// to that task again.
    private static func streamingRepository() -> ScriptedKagentRepository {
        let repository = ScriptedKagentRepository()
        repository.willStream(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Partial")], keepingStreamOpen: true
        )
        return repository
    }

    /// Sends a message and waits until the chat is streaming the reply.
    private func streamsTurn(_ chat: KagentChatViewModel, through repository: ScriptedKagentRepository) async {
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "a" }
    }

    private func settle() async {
        for _ in 0..<400 {
            await Task.yield()
        }
    }

    private func waitUntil(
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

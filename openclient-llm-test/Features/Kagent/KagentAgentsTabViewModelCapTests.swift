//
//  KagentAgentsTabViewModelCapTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The cap over how many chats stream at once across the app: the oldest other stream closes
/// when one too many opens, the closed chat keeps what it showed and catches up when its session
/// is opened again, and a turn waiting for an answer is not counted.
@MainActor
final class KagentAgentsTabViewModelCapTests: XCTestCase {
    private static let agent = KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer")

    private static func session(_ id: String) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: Self.agent.id, name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    private func makeCapSUT(_ doubles: ChatDoubles) -> KagentAgentsTabViewModel {
        KagentAgentsTabViewModel(
            makeRepository: { StubAgentRepository() },
            makeChat: { agent, session in doubles.makeChat(agent, session) },
            isSignedIn: { true },
            connectivity: MockKagentConnectivityMonitor()
        )
    }

    /// Sends a message and waits until the chat is streaming the reply.
    private func streamsTurn(_ chat: KagentChatViewModel) async {
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "a" }
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The chats did not reach the expected state", file: file, line: line)
    }

    // MARK: - Streaming cap

    func test_streamingCap_anotherStreamOpening_closesTheOldestStreamAndLeavesItsRunGoing() async {
        // Given: three chats of one agent streaming, the first of them the longest.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let doubles = ChatDoubles(defaultRepository: chatRepository)
        let sut = makeCapSUT(doubles)
        let sessions = (1...4).map { Self.session("session-\($0)") }
        var chats: [KagentChatViewModel] = []
        for session in sessions.prefix(KagentAgentsTabViewModel.maximumStreamingChats) {
            let chat = sut.chat(for: session, agent: Self.agent)
            chats.append(chat)
            await streamsTurn(chat)
        }
        XCTAssertEqual(chats.map(\.phase), [.streaming, .streaming, .streaming])

        // When: a fourth chat opens its stream.
        let newest = sut.chat(for: sessions[3], agent: Self.agent)
        await streamsTurn(newest)

        // Then: the stream that began first closed without stopping its run, its background task
        // ended, and it keeps what it showed for the tab's answer to read or the session's reopen
        // to attach to.
        XCTAssertEqual(newest.phase, .streaming)
        XCTAssertEqual(chats[0].phase, .idle)
        XCTAssertEqual(chats[1].phase, .streaming)
        XCTAssertEqual(chats[2].phase, .streaming)
        XCTAssertEqual(chats[0].blocks.map(\.text), ["Hello", "Par"])
        XCTAssertEqual(chatRepository.recordedCancelledRuns, [])
        XCTAssertEqual(doubles.background(sessions[0])?.completionResults, [false])
        XCTAssertEqual(doubles.background(sessions[1])?.completionResults, [])
        XCTAssertEqual(doubles.background(sessions[2])?.completionResults, [])
        XCTAssertEqual(doubles.background(sessions[3])?.completionResults, [])
    }

    func test_streamingCap_aSessionOpenedAgain_keepsTheChatTheCapClosed() async {
        // Given: three chats streaming, and a fourth that closed the first one's stream.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let doubles = ChatDoubles(defaultRepository: chatRepository)
        let sut = makeCapSUT(doubles)
        let sessions = (1...4).map { Self.session("session-\($0)") }
        var chats: [KagentChatViewModel] = []
        for session in sessions {
            let chat = sut.chat(for: session, agent: Self.agent)
            chats.append(chat)
            await streamsTurn(chat)
        }
        XCTAssertEqual(chats[0].phase, .idle)

        // When: the session whose stream the cap closed is opened again, while the run it left on
        // the server keeps going.
        let reopened = sut.chat(for: sessions[0], agent: Self.agent)
        chatRepository.willLoad(
            transcript: [.message(id: "user-1", role: .user, text: "Hello"), .turnRunning(taskID: "task-1")],
            for: sessions[0].id
        )
        chatRepository.willSubscribe(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par and the rest")],
            keepingStreamOpen: true
        )
        reopened.send(.viewAppeared)

        // Then: it is the same chat, with its rows, and its catch-up attaches to the run again.
        XCTAssertTrue(reopened === chats[0])
        XCTAssertEqual(doubles.background(sessions[0])?.beginCallCount, 1)
        await waitUntil { reopened.phase == .streaming }
        XCTAssertEqual(chatRepository.recordedSubscribedTaskIDs, ["task-1"])
        XCTAssertEqual(chatRepository.recordedCancelledRuns, [])
        XCTAssertEqual(
            chatRepository.recordedCalls,
            ["streamTurn", "streamTurn", "streamTurn", "streamTurn", "loadTranscript", "subscribeToTurn"]
        )
    }

    func test_streamingCap_aChatWaitingForAnAnswer_holdsNoStreamAndIsNotCounted() async {
        // Given: two chats streaming, and a third of the same agent parked on a question.
        let openRepository = ScriptedKagentRepository()
        openRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let questionRepository = ScriptedKagentRepository()
        questionRepository.willStream(
            events: [.taskStarted(id: "task-2"), .questionAsked(KagentTurnFixtures.request), .finished(.inputRequired)]
        )
        let doubles = ChatDoubles(defaultRepository: openRepository)
        let sut = makeCapSUT(doubles)
        let sessions = (1...4).map { Self.session("session-\($0)") }
        let waitingSession = sessions[2]
        doubles.repositories[waitingSession.id] = questionRepository
        let first = sut.chat(for: sessions[0], agent: Self.agent)
        let second = sut.chat(for: sessions[1], agent: Self.agent)
        let waiting = sut.chat(for: waitingSession, agent: Self.agent)
        await streamsTurn(first)
        await streamsTurn(second)
        waiting.send(.draftChanged("Ask me"))
        waiting.send(.sendTapped)
        await waitUntil { waiting.isWaitingForAnswer }

        // When: a fourth chat opens its stream.
        let newest = sut.chat(for: sessions[3], agent: Self.agent)
        await streamsTurn(newest)

        // Then: the waiting turn holds no stream, so three streams fit inside the cap and none of
        // them closes.
        XCTAssertEqual(newest.phase, .streaming)
        XCTAssertEqual(first.phase, .streaming)
        XCTAssertEqual(second.phase, .streaming)
        XCTAssertTrue(waiting.isWaitingForAnswer)
        XCTAssertEqual(doubles.background(sessions[0])?.completionResults, [])
        XCTAssertEqual(doubles.background(waitingSession)?.completionResults, [false])
    }
}

/// The scripted repository and background task each chat of a cap test was built with, by the
/// session the chat belongs to. Confined to the main actor, where the chats are built and run.
@MainActor
private final class ChatDoubles {
    let defaultRepository: ScriptedKagentRepository
    var repositories: [String: ScriptedKagentRepository] = [:]
    private var backgrounds: [String: MockStreamingBackgroundUseCase] = [:]

    init(defaultRepository: ScriptedKagentRepository) {
        self.defaultRepository = defaultRepository
    }

    func makeChat(_ agent: KagentAgentSummary, _ session: KagentSessionSummary?) -> KagentChatViewModel {
        let key = session?.id ?? "new"
        let background = MockStreamingBackgroundUseCase()
        backgrounds[key] = background
        return KagentChatViewModel(
            agent: agent, session: session, repository: repositories[key] ?? defaultRepository,
            settingsManager: MockSettingsManager(), backgroundUseCase: background, isSignedIn: { true }
        )
    }

    /// The background task of the chat a cap test opened for a session, or `nil` when no chat was
    /// opened for it, which fails the assertion that reads it.
    func background(_ session: KagentSessionSummary) -> MockStreamingBackgroundUseCase? {
        backgrounds[session.id]
    }
}

/// Answers `listAgents` with two agents, so a cap test's tab loads its list, and nothing else:
/// a chat that streams is all a cap test opens.
private actor StubAgentRepository: KagentRepository {
    private let agents = [
        KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer"),
        KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    ]

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] { agents }

    func currentUser() async throws -> KagentUser { throw StubError.unexpectedCall }

    func getAgent(id: String) async throws -> KagentAgentDetail { throw StubError.unexpectedCall }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] { throw StubError.unexpectedCall }

    func getSession(id: String) async throws -> KagentSessionSummary { throw StubError.unexpectedCall }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        throw StubError.unexpectedCall
    }

    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> KagentTurnStream {
        throw StubError.unexpectedCall
    }
}

private enum StubError: Error {
    case unexpectedCall
}

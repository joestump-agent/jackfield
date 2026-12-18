//
//  KagentAgentsTabViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KagentAgentsTabViewModelTests: XCTestCase {
    // MARK: - Tests

    func test_send_viewAppeared_whileLoading_showsLoadingThenAgents() async {
        // Given
        let agents = Self.agents
        let repository = StubKagentRepository(result: .success(agents))
        let sut = makeSUT(repository: repository, isSignedIn: true)

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .loading)
        await waitUntil { sut.state == .loaded(agents) }
        XCTAssertEqual(sut.isRefreshing, false)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 1)
    }

    func test_send_viewAppeared_whenSignedOut_showsSignedOutWithoutRequest() async {
        // Given
        let repository = StubKagentRepository(result: .success(Self.agents))
        let sut = makeSUT(repository: repository, isSignedIn: false)

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 0)
    }

    func test_send_refreshTapped_afterSignOut_showsSignedOutAndClearsAgents() async {
        // Given
        let repository = StubKagentRepository(result: .success(Self.agents))
        let isSignedIn = SignedInFlag(value: true)
        let sut = makeSUT(repository: repository, signedInFlag: isSignedIn)
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded(Self.agents) }

        // When
        isSignedIn.value = false
        sut.send(.refreshTapped)

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        XCTAssertEqual(sut.isRefreshing, false)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 1)
    }

    func test_send_viewAppeared_emptyList_showsEmpty() async {
        // Given
        let sut = makeSUT(repository: StubKagentRepository(result: .success([])), isSignedIn: true)

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .empty }
    }

    func test_send_viewAppeared_kagentFailure_showsLocalizedFailure() async {
        // Given
        let sut = makeSUT(
            repository: StubKagentRepository(result: .failure(KagentError.unavailable)),
            isSignedIn: true
        )

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .failed(KagentError.unavailable.localizedDescription) }
    }

    func test_send_viewAppeared_rejectedToken_showsSignedOut() async {
        // Given
        let sut = makeSUT(
            repository: StubKagentRepository(result: .failure(KagentError.unauthenticated)),
            isSignedIn: true
        )

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .signedOut }
    }

    func test_send_viewAppeared_unknownError_showsGenericFailure() async {
        // Given
        struct Unexpected: Error {}
        let sut = makeSUT(repository: StubKagentRepository(result: .failure(Unexpected())), isSignedIn: true)

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .failed(String(localized: "The agents could not be loaded. Try again.")) }
    }

    func test_send_retryTapped_afterFailure_reloads() async {
        // Given
        let repository = StubKagentRepository(result: .failure(KagentError.unavailable))
        let sut = makeSUT(repository: repository, isSignedIn: true)
        sut.send(.viewAppeared)
        await waitUntil {
            if case .failed = sut.state { return true }
            return false
        }

        // When
        await repository.setResult(.success(Self.agents))
        sut.send(.retryTapped)

        // Then
        XCTAssertEqual(sut.isRefreshing, true)
        await waitUntil { sut.state == .loaded(Self.agents) }
        XCTAssertEqual(sut.isRefreshing, false)
    }

    func test_refresh_whileLoaded_refreshesAndReturnsWhenSettled() async {
        // Given
        let repository = StubKagentRepository(result: .success(Self.agents))
        let sut = makeSUT(repository: repository, isSignedIn: true)
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded(Self.agents) }
        let other = [KagentAgentSummary(id: "default/other", namespace: "default", name: "Other")]
        await repository.setResult(.success(other))
        // When
        await sut.refresh()

        // Then
        XCTAssertEqual(sut.state, .loaded(other))
        XCTAssertEqual(sut.isRefreshing, false)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 2)
    }

    // MARK: - Tests - session change

    func test_send_sessionChanged_newSession_reloadsFromANewRepository() async {
        // Given: the list of the session that was signed in when the tab first appeared
        let other = [KagentAgentSummary(id: "default/other", namespace: "default", name: "Other")]
        let previous = StubKagentRepository(result: .success(Self.agents))
        let current = StubKagentRepository(result: .success(other))
        var repositories: [any KagentRepository] = [previous, current]
        let sut = KagentAgentsTabViewModel(
            makeRepository: { repositories.removeFirst() }, isSignedIn: { true },
            connectivity: MockKagentConnectivityMonitor()
        )
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded(Self.agents) }

        // When: the user signed out and in again, possibly to another server
        sut.send(.sessionChanged)

        // Then: the previous list is gone at once, and the previous server is not asked again
        XCTAssertEqual(sut.state, .loading)
        await waitUntil { sut.state == .loaded(other) }
        let previousCallCount = await previous.listAgentsCallCount
        XCTAssertEqual(previousCallCount, 1)
        XCTAssertTrue(repositories.isEmpty)
    }

    func test_send_sessionChanged_signedOut_dropsTheListWithoutRequest() async {
        // Given
        let repository = StubKagentRepository(result: .success(Self.agents))
        let isSignedIn = SignedInFlag(value: true)
        let sut = makeSUT(repository: repository, signedInFlag: isSignedIn)
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded(Self.agents) }

        // When
        isSignedIn.value = false
        sut.send(.sessionChanged)

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        XCTAssertFalse(sut.hasSession)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 1)
    }

    func test_send_refreshTapped_sameSession_keepsItsRepository() async {
        // Given
        var builds = 0
        let repository = StubKagentRepository(result: .success(Self.agents))
        let sut = KagentAgentsTabViewModel(
            makeRepository: {
                builds += 1
                return repository
            },
            isSignedIn: { true },
            connectivity: MockKagentConnectivityMonitor()
        )
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded(Self.agents) }

        // When
        await sut.refresh()

        // Then
        XCTAssertEqual(builds, 1)
    }

    // MARK: - Open chats

    func test_chat_sameSessionTwice_isTheSameChat_andAnotherSessionHasItsOwn() {
        // Given
        let sut = makeSUT(repository: StubKagentRepository(result: .success(Self.agents)), isSignedIn: true)
        let firstSession = Self.session("session-1", agent: Self.agents[0])
        let secondSession = Self.session("session-2", agent: Self.agents[0])

        // When: the agent's chat list opens one session's chat twice, and another session's.
        let first = sut.chat(for: firstSession, agent: Self.agents[0])
        let again = sut.chat(for: firstSession, agent: Self.agents[0])
        let other = sut.chat(for: secondSession, agent: Self.agents[0])

        // Then: leaving a session's chat and coming back finds the one it left, and a second
        // session of the same agent has a chat of its own.
        XCTAssertTrue(first === again)
        XCTAssertFalse(first === other)
        XCTAssertEqual(first.session, firstSession)
        XCTAssertEqual(other.session, secondSession)
        XCTAssertEqual(first.agent, Self.agents[0])
    }

    func test_newChat_sameAgentTwice_isTheSameChat_andEveryChatOfASessionItsOwn() {
        // Given
        let sut = makeSUT(repository: StubKagentRepository(result: .success(Self.agents)), isSignedIn: true)

        // When
        let first = sut.newChat(for: Self.agents[0])
        let again = sut.newChat(for: Self.agents[0])
        let otherAgent = sut.newChat(for: Self.agents[1])
        let sessionChat = sut.chat(for: Self.session("session-1", agent: Self.agents[0]), agent: Self.agents[0])

        // Then: an agent has one unsaved chat, which belongs to no session until something is
        // sent there, and it is not the chat of any session.
        XCTAssertTrue(first === again)
        XCTAssertFalse(first === otherAgent)
        XCTAssertFalse(first === sessionChat)
        XCTAssertNil(first.session)
        XCTAssertNil(otherAgent.session)
    }

    func test_chat_afterTheNewChatsFirstMessageCreatedItsSession_isTheChatThatSentIt() async {
        // Given: an agent's unsaved chat over a repository whose session creation succeeds.
        let created = Self.session("created-session", agent: Self.agents[0])
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willCreate(session: created)
        chatRepository.willStream(events: [
            .taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Hi"), .finished(.completed)
        ])
        let sut = KagentAgentsTabViewModel(
            makeRepository: { StubKagentRepository(result: .success(Self.agents)) },
            makeChat: { agent, session in
                KagentChatViewModel(
                    agent: agent, session: session, repository: chatRepository,
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    isSignedIn: { true }
                )
            },
            isSignedIn: { true },
            connectivity: MockKagentConnectivityMonitor()
        )
        let unsaved = sut.newChat(for: Self.agents[0])
        unsaved.send(.draftChanged("Hello"))
        unsaved.send(.sendTapped)
        await waitUntil { unsaved.session == created && !unsaved.isTurnActive }

        // When: the sessions list opens the session the message created.
        let opened = sut.chat(for: created, agent: Self.agents[0])

        // Then: it is the chat that sent the message, with what it showed, and the agent has a
        // fresh unsaved chat again.
        XCTAssertTrue(opened === unsaved)
        XCTAssertEqual(opened.blocks.map(\.text), ["Hello", "Hi"])
        XCTAssertFalse(sut.newChat(for: Self.agents[0]) === unsaved)
    }

    func test_send_sessionChanged_dropsTheOpenChatsAndTheOpenAgent() async {
        // Given
        let sut = makeSUT(repository: StubKagentRepository(result: .success(Self.agents)), isSignedIn: true)
        sut.openAgent = Self.agents[0]
        let session = Self.session("session-1", agent: Self.agents[0])
        let sessionChat = sut.chat(for: session, agent: Self.agents[0])
        let unsavedChat = sut.newChat(for: Self.agents[0])

        // When
        sut.send(.sessionChanged)

        // Then: the chats of the session that ended are gone, with what they showed.
        XCTAssertNil(sut.openAgent)
        XCTAssertFalse(sut.chat(for: session, agent: Self.agents[0]) === sessionChat)
        XCTAssertFalse(sut.newChat(for: Self.agents[0]) === unsavedChat)
    }

    func test_send_sessionChanged_closesTheStreamOfAChatStillStreaming() async {
        // Given: a session's chat streaming a turn that stays open.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let background = MockStreamingBackgroundUseCase()
        let session = Self.session(KagentTurnFixtures.sessionID, agent: Self.agents[0])
        let sut = KagentAgentsTabViewModel(
            makeRepository: { StubKagentRepository(result: .success(Self.agents)) },
            makeChat: { agent, session in
                KagentChatViewModel(
                    agent: agent, session: session, repository: chatRepository,
                    settingsManager: MockSettingsManager(), backgroundUseCase: background, isSignedIn: { true }
                )
            },
            isSignedIn: { true },
            connectivity: MockKagentConnectivityMonitor()
        )
        let chat = sut.chat(for: session, agent: Self.agents[0])
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "a" }

        // When
        sut.send(.sessionChanged)

        // Then: the stream closes, its background task ends, and the run is left to the server.
        XCTAssertTrue(chatRepository.isClientStreamCancelled)
        XCTAssertEqual(chatRepository.recordedCancelledRuns, [])
        XCTAssertEqual(chat.blocks, [])
        XCTAssertEqual(background.completionResults, [false])
    }

    func test_send_sceneEvents_reachEveryOpenChat() {
        // Given: two sessions' chats of one agent and another agent's unsaved chat.
        let sut = makeSUT(repository: StubKagentRepository(result: .success(Self.agents)), isSignedIn: true)
        let chats = [
            sut.chat(for: Self.session("session-1", agent: Self.agents[0]), agent: Self.agents[0]),
            sut.chat(for: Self.session("session-2", agent: Self.agents[0]), agent: Self.agents[0]),
            sut.newChat(for: Self.agents[1])
        ]

        // When
        sut.send(.sceneEnteredBackground)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [false, false, false])

        // When
        sut.send(.sceneBecameActive)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [true, true, true])
    }

    // MARK: - Private

    private static let agents = [
        KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer"),
        KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    ]

    private func makeSUT(
        repository: any KagentRepository,
        isSignedIn: Bool = true
    ) -> KagentAgentsTabViewModel {
        KagentAgentsTabViewModel(
            makeRepository: { repository }, makeChat: Self.makeChat, isSignedIn: { isSignedIn },
            connectivity: MockKagentConnectivityMonitor()
        )
    }

    /// A chat over a scripted repository, so no test builds a client for a real server.
    private static func makeChat(
        _ agent: KagentAgentSummary, _ session: KagentSessionSummary?
    ) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: ScriptedKagentRepository(),
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            isSignedIn: { true }
        )
    }

    private static func session(_ id: String, agent: KagentAgentSummary) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: agent.id, name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    private func makeSUT(
        repository: any KagentRepository,
        signedInFlag: SignedInFlag
    ) -> KagentAgentsTabViewModel {
        KagentAgentsTabViewModel(
            makeRepository: { repository }, isSignedIn: { signedInFlag.value },
            connectivity: MockKagentConnectivityMonitor()
        )
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not met")
    }
}

/// A signed-in flag the test flips, for a session that ends while the tab is open.
@MainActor
private final class SignedInFlag {
    var value: Bool

    init(value: Bool) {
        self.value = value
    }
}

/// Answers `listAgents` with a scripted result and counts the calls. An actor, so a load that
/// outlives its test cannot race the assertion.
private actor StubKagentRepository: KagentRepository {
    private(set) var listAgentsCallCount = 0
    private var result: Result<[KagentAgentSummary], any Error>

    init(result: Result<[KagentAgentSummary], any Error>) {
        self.result = result
    }

    func setResult(_ newResult: Result<[KagentAgentSummary], any Error>) {
        result = newResult
    }

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] {
        listAgentsCallCount += 1
        return try result.get()
    }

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

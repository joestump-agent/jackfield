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
            conversationRepository: MockConversationRepository(),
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
            conversationRepository: MockConversationRepository(),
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

    func test_chat_sameAgentTwice_isTheSameChat_andAnotherAgentHasItsOwn() {
        // Given
        let sut = makeSUT(repository: StubKagentRepository(result: .success(Self.agents)), isSignedIn: true)

        // When
        let first = sut.chat(for: Self.agents[0])
        let again = sut.chat(for: Self.agents[0])
        let other = sut.chat(for: Self.agents[1])

        // Then: leaving a chat and coming back finds the turn it left.
        XCTAssertTrue(first === again)
        XCTAssertFalse(first === other)
        XCTAssertEqual(other.agent, Self.agents[1])
    }

    func test_send_sessionChanged_dropsTheOpenChatsAndTheOpenAgent() async {
        // Given
        let sut = makeSUT(repository: StubKagentRepository(result: .success(Self.agents)), isSignedIn: true)
        sut.openAgent = Self.agents[0]
        let before = sut.chat(for: Self.agents[0])

        // When
        sut.send(.sessionChanged)

        // Then: the chats of the session that ended are gone, with what they showed.
        XCTAssertNil(sut.openAgent)
        XCTAssertFalse(sut.chat(for: Self.agents[0]) === before)
    }

    func test_send_sessionChanged_closesTheStreamOfAChatStillStreaming() async {
        // Given
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let session = KagentSessionSummary(
            id: KagentTurnFixtures.sessionID, agentID: Self.agents[0].id, name: "Drafting", state: .ready,
            updatedAt: nil, failureMessage: nil
        )
        let sut = KagentAgentsTabViewModel(
            makeRepository: { StubKagentRepository(result: .success(Self.agents)) },
            makeChat: { agent, _ in
                KagentChatViewModel(
                    agent: agent, session: session, repository: chatRepository, settingsManager: MockSettingsManager(),
                    backgroundUseCase: MockStreamingBackgroundUseCase(),
                    conversationRepository: MockConversationRepository(), isSignedIn: { true }
                )
            },
            isSignedIn: { true },
            conversationRepository: MockConversationRepository(),
            connectivity: MockKagentConnectivityMonitor()
        )
        let chat = sut.chat(for: Self.agents[0])
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "a" }

        // When
        sut.send(.sessionChanged)

        // Then: the stream closes, and the run is left to the server.
        XCTAssertTrue(chatRepository.isClientStreamCancelled)
        XCTAssertEqual(chatRepository.recordedCancelledRuns, [])
        XCTAssertEqual(chat.blocks, [])
    }

    func test_send_sceneEvents_reachEveryOpenChat() {
        // Given
        let sut = makeSUT(repository: StubKagentRepository(result: .success(Self.agents)), isSignedIn: true)
        let chats = Self.agents.map { sut.chat(for: $0) }

        // When
        sut.send(.sceneEnteredBackground)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [false, false])

        // When
        sut.send(.sceneBecameActive)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [true, true])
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
            conversationRepository: MockConversationRepository(),
            connectivity: MockKagentConnectivityMonitor()
        )
    }

    /// A chat over a scripted repository, so no test builds a client for a real server.
    private static func makeChat(_ agent: KagentAgentSummary, _ session: KagentSessionSummary?) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, repository: ScriptedKagentRepository(), settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    private func makeSUT(
        repository: any KagentRepository,
        signedInFlag: SignedInFlag
    ) -> KagentAgentsTabViewModel {
        KagentAgentsTabViewModel(
            makeRepository: { repository }, isSignedIn: { signedInFlag.value },
            conversationRepository: MockConversationRepository(),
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

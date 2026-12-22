//
//  KagentOpenChatsViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The owner of the open agent chats: one chat per conversation and per context, the stream cap
/// across the chats, the activity a chat-list row reads, and the reconciliation that gives every
/// session the server holds a local conversation and binding.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class KagentOpenChatsViewModelTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var conversationsRepository: MockConversationRepository!
    private var agent: KagentAgentSummary!

    // MARK: - Setup

    override func setUp() async throws {
        conversationsRepository = MockConversationRepository()
        agent = KagentAgentSummary(
            id: "kagent/coder", namespace: "kagent", name: "coder", description: nil, modelName: nil
        )
    }

    override func tearDown() async throws {
        conversationsRepository = nil
        agent = nil
        try await super.tearDown()
    }

    // MARK: - Tests — One chat per conversation and per context

    func test_chatKeepsTheSameChatForTheSameConversation() async throws {
        // Given
        let viewModel = makeOpenChats()
        let conversation = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))

        // When
        let first = viewModel.chat(for: conversation, agent: agent)
        let second = viewModel.chat(for: conversation, agent: agent)

        // Then
        XCTAssertTrue(first === second)
        XCTAssertEqual(viewModel.openChats.count, 1)
    }

    func test_chatReusesTheChatAlreadyOpenOnTheBoundSession() async throws {
        // Given: two conversations bound to the same session, as a first turn can leave.
        let viewModel = makeOpenChats()
        let first = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let second = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let openChat = viewModel.chat(for: first, agent: agent)
        openChat.session = KagentSessionSummary(
            id: "sess-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
        viewModel.boundSessionIDs = [first.id: "sess-1", second.id: "sess-1"]

        // When
        let reused = viewModel.chat(for: second, agent: agent)

        // Then
        XCTAssertTrue(reused === openChat)
    }

    // MARK: - Tests — The stream cap

    func test_streamCap_closesTheOldestChatWhenAFourthStarts() async throws {
        // Given: four conversations, each opened as its own chat.
        let viewModel = makeOpenChats()
        var chats: [KagentChatViewModel] = []
        for index in 0..<4 {
            let conversation = Conversation(
                id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
            )
            let chat = viewModel.chat(for: conversation, agent: agent)
            chat.session = KagentSessionSummary(
                id: "sess-\(index)", agentID: "kagent/coder", name: "Coder", state: .ready,
                updatedAt: nil, failureMessage: nil
            )
            chat.phase = .streaming
            chat.taskID = "task-\(index)"
            chats.append(chat)
        }

        // When: each chat begins streaming in turn, past the cap of three.
        for chat in chats { chat.onTurnBeganStreaming?() }

        // Then: the cap holds three, and the oldest was closed.
        XCTAssertEqual(KagentOpenChatsViewModel.maximumStreamingChats, 3)
        XCTAssertEqual(viewModel.streamingChats.count, 3)
        XCTAssertFalse(viewModel.streamingChats.contains { $0.chat === chats[0] })
        XCTAssertTrue(chats[0].needsResume)
    }

    func test_streamCap_theVisibleChatKeepsItsStreamWhenItIsTheOldest() async throws {
        // Given: four conversations, each opened as its own chat, the first one on screen.
        let viewModel = makeOpenChats()
        var chats: [KagentChatViewModel] = []
        for index in 0..<4 {
            let conversation = Conversation(
                id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
            )
            let chat = viewModel.chat(for: conversation, agent: agent)
            chat.session = KagentSessionSummary(
                id: "sess-\(index)", agentID: "kagent/coder", name: "Coder", state: .ready,
                updatedAt: nil, failureMessage: nil
            )
            chat.phase = .streaming
            chat.taskID = "task-\(index)"
            chats.append(chat)
        }
        viewModel.markVisible(chats[0])

        // When: each chat begins streaming in turn, past the cap of three.
        for chat in chats { chat.onTurnBeganStreaming?() }

        // Then: the visible chat keeps its stream even though it is the oldest, and the oldest
        // hidden stream is the one that yields.
        XCTAssertEqual(viewModel.streamingChats.count, 3)
        XCTAssertTrue(viewModel.streamingChats.contains { $0.chat === chats[0] })
        XCTAssertFalse(viewModel.streamingChats.contains { $0.chat === chats[1] })
        XCTAssertTrue(chats[1].needsResume)
    }

    func test_chatReusesTheChatAlreadyOpenOnTheBoundContext() async throws {
        // Given: two conversations bound to the same A2A context, as a first turn can leave.
        let viewModel = makeOpenChats()
        let first = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let second = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let openChat = viewModel.chat(for: first, agent: agent)
        openChat.agentContextID = "ctx-1"
        viewModel.boundContextIDs = [first.id: "ctx-1", second.id: "ctx-1"]

        // When
        let reused = viewModel.chat(for: second, agent: agent)

        // Then
        XCTAssertTrue(reused === openChat)
    }

    func test_chatsThatAreNeitherVisibleNorStreaming_areReleased() async throws {
        // Given: two idle chats, the second one becoming the visible one.
        let viewModel = makeOpenChats()
        let firstConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let secondConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let firstChat = viewModel.chat(for: firstConversation, agent: agent)
        let secondChat = viewModel.chat(for: secondConversation, agent: agent)

        // Then: the hidden idle chat is released, and asking for its conversation again makes
        // a fresh chat.
        XCTAssertEqual(viewModel.openChats.count, 1)
        XCTAssertTrue(viewModel.openChats.first === secondChat)
        let reopened = viewModel.chat(for: firstConversation, agent: agent)
        XCTAssertTrue(reopened !== firstChat)
    }

    func test_noteChatTargetChanged_closesTheSupersededChat() async throws {
        // Given: two chats on the same context, one of them streaming.
        let viewModel = makeOpenChats()
        let firstConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let secondConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let firstChat = viewModel.chat(for: firstConversation, agent: agent)
        firstChat.session = KagentSessionSummary(
            id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
        firstChat.agentContextID = "ctx-1"
        firstChat.phase = .streaming
        firstChat.taskID = "task-1"
        firstChat.onTurnBeganStreaming?()
        let secondChat = viewModel.chat(for: secondConversation, agent: agent)
        secondChat.session = KagentSessionSummary(
            id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )

        // When: the second chat's target changes onto the first chat's context.
        secondChat.onTargetChanged?()

        // Then: the superseded chat gives up its stream and leaves the owner.
        XCTAssertTrue(firstChat.needsResume)
        XCTAssertFalse(viewModel.openChats.contains { $0 === firstChat })
        XCTAssertTrue(viewModel.openChats.contains { $0 === secondChat })
        XCTAssertTrue(viewModel.contextChats["ctx-1"] === secondChat)
    }

    // MARK: - Tests — Activity

    func test_activity_reportsTheRunningOrWaitingStateOfAnOpenChat() async throws {
        // Given
        let viewModel = makeOpenChats()
        let conversation = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let chat = viewModel.chat(for: conversation, agent: agent)
        chat.session = KagentSessionSummary(
            id: "sess-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
        chat.taskID = "task-1"
        chat.phase = .streaming

        // When / Then: a running turn reports working with its task.
        let running = viewModel.activity(agentID: "kagent/coder", session: "sess-1")
        XCTAssertEqual(running?.state, .working)
        XCTAssertEqual(running?.taskIDs, ["task-1"])

        // A parked turn reports input-required.
        chat.phase = .idle
        chat.pendingQuestion = KagentQuestionRequest(
            id: "req-1", taskID: "task-1",
            questions: [KagentQuestion(prompt: "Which?", choices: [], allowsMultiple: false)]
        )
        let waiting = viewModel.activity(agentID: "kagent/coder", session: "sess-1")
        XCTAssertEqual(waiting?.state, .inputRequired)

        // An idle chat with no open chat on the session reports nothing.
        chat.pendingQuestion = nil
        XCTAssertNil(viewModel.activity(agentID: "kagent/coder", session: "sess-2"))
    }

    // MARK: - Tests — Dropping and reconciling

    func test_dropChatsRemovesTheAgentsChats() async throws {
        // Given
        let viewModel = makeOpenChats()
        let conversation = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let chat = viewModel.chat(for: conversation, agent: agent)
        chat.session = KagentSessionSummary(
            id: "sess-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
        chat.phase = .streaming
        chat.onTurnBeganStreaming?()

        // When
        viewModel.dropChats(forAgent: "kagent/coder")

        // Then
        XCTAssertTrue(viewModel.openChats.isEmpty)
        XCTAssertTrue(viewModel.contextChats.isEmpty)
        XCTAssertTrue(viewModel.streamingChats.isEmpty)
    }

    func test_reconcile_givesEverySessionAConversationAndBinding() async throws {
        // Given: the server holds a session this device has no conversation for.
        let repository = FakeKagentRepository(sessions: [
            KagentSessionSummary(
                id: "sess-1", agentID: "kagent/coder", name: "Coder session", state: .ready,
                updatedAt: Date(timeIntervalSince1970: 100), failureMessage: nil
            ),
        ])
        let viewModel = makeOpenChats(repository: repository, signInID: "sign-in-1")

        // When
        viewModel.send(.viewAppeared)
        await viewModel.settleHistoryReconciliation()

        // Then: the session gained a conversation under the agent's model id and a binding.
        let conversation = try XCTUnwrap(conversationsRepository.conversations.first)
        XCTAssertEqual(conversation.title, "Coder session")
        XCTAssertEqual(conversation.modelId, Conversation.kagentAgentModelID(for: "kagent/coder"))
        let binding = try XCTUnwrap(conversationsRepository.agentBindings.first)
        XCTAssertEqual(binding.conversationId, conversation.id)
        XCTAssertEqual(binding.agentID, "kagent/coder")
        XCTAssertEqual(binding.sessionID, "sess-1")
        XCTAssertEqual(binding.signInID, "sign-in-1")
    }

    func test_reconcile_deletesTheConversationOfASessionTheServerDropped() async throws {
        // Given: a binding names a session under this sign-in, but the server holds no sessions.
        let conversationID = UUID()
        conversationsRepository.conversations = [
            Conversation(
                id: conversationID, title: "Old", modelId: Conversation.kagentAgentModelID(for: "kagent/coder")
            )
        ]
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: conversationID, agentID: "kagent/coder", sessionID: "sess-gone",
                contextID: "sess-gone", signInID: "sign-in-1"
            )
        ]
        let repository = FakeKagentRepository(sessions: [])
        let viewModel = makeOpenChats(repository: repository, signInID: "sign-in-1")

        // When
        viewModel.send(.viewAppeared)
        await viewModel.settleHistoryReconciliation()

        // Then: the conversation of the dropped session is gone.
        XCTAssertEqual(conversationsRepository.deletedIds, [conversationID])
    }

    func test_sessionChanged_cancelsAReconcileStillInFlight() async throws {
        // Given: a reconcile in flight, waiting on the server's session listing.
        let repository = GatedKagentRepository()
        let viewModel = makeOpenChats(repository: repository)
        viewModel.send(.viewAppeared)
        await waitUntil { repository.listSessionsCallCount == 1 }

        // When: the session changes while the reconcile is in flight.
        viewModel.send(.sessionChanged)
        repository.releaseGate()
        await viewModel.settleHistoryReconciliation()

        // Then: the first reconcile was cancelled in flight, and the second one ran.
        XCTAssertTrue(repository.recordedCancellationWhileInFlight)
        XCTAssertEqual(repository.listSessionsCallCount, 2)
    }

    // MARK: - Helpers

    private func makeOpenChats(
        repository: (any KagentRepository)? = nil,
        signInID: String? = nil
    ) -> KagentOpenChatsViewModel {
        KagentOpenChatsViewModel(
            makeRepository: { repository ?? FakeKagentRepository(sessions: []) },
            makeChat: { agent, session, conversation in
                KagentChatViewModel(
                    agent: agent, session: session, conversation: conversation,
                    conversationRepository: self.conversationsRepository
                )
            },
            isSignedIn: { true },
            signInID: { signInID },
            conversationRepository: conversationsRepository,
            connectivity: FakeConnectivity()
        )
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

// MARK: - Doubles

/// A kagent repository that answers `listSessions` with the sessions it was given.
private final class FakeKagentRepository: KagentRepository, @unchecked Sendable {
    let sessions: [KagentSessionSummary]

    init(sessions: [KagentSessionSummary]) {
        self.sessions = sessions
    }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] { sessions }

    func streamTurn(sessionID: String, agentID: String, text: String, messageID: String) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState { .cancelled }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        KagentTranscript(entries: [], lastActivityAt: nil)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? { nil }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] { [] }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: "sess-new", agentID: agentID, name: name, state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    func getSession(id: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }
}

/// A kagent repository whose first `listSessions` waits on a gate the test releases, so a test can
/// drive a reconcile that is still in flight.
///
/// Safety: `lock` guards every stored property. The view model's reconcile task and the test touch
/// them from different tasks, and the lock is what makes those accesses safe.
private final class GatedKagentRepository: KagentRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var callCount = 0
    private var gate: CheckedContinuation<Void, Never>?
    private var cancellationRecorded = false

    var listSessionsCallCount: Int {
        lock.withLock { callCount }
    }

    var recordedCancellationWhileInFlight: Bool {
        lock.withLock { cancellationRecorded }
    }

    /// Lets the first `listSessions` return.
    func releaseGate() {
        let gate = lock.withLock {
            let gate = self.gate
            self.gate = nil
            return gate
        }
        gate?.resume()
    }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] {
        let call = lock.withLock {
            callCount += 1
            return callCount
        }
        guard call == 1 else { return [] }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                lock.withLock { gate = continuation }
            }
        } onCancel: {
            lock.withLock { cancellationRecorded = true }
        }
        return []
    }

    func streamTurn(sessionID: String, agentID: String, text: String, messageID: String) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState { .cancelled }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        KagentTranscript(entries: [], lastActivityAt: nil)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? { nil }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] { [] }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: "sess-new", agentID: agentID, name: name, state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    func getSession(id: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }
}

/// A connectivity monitor whose stream stays silent.
private final class FakeConnectivity: KagentConnectivityMonitoring, @unchecked Sendable {
    let events: AsyncStream<KagentConnectivityEvent>
    private let continuation: AsyncStream<KagentConnectivityEvent>.Continuation

    init() {
        var continuation: AsyncStream<KagentConnectivityEvent>.Continuation!
        events = AsyncStream<KagentConnectivityEvent> { continuation = $0 }
        self.continuation = continuation
    }

    func start() {}
    func stop() { continuation.finish() }
}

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
        openChat.engine.session = KagentSessionSummary(
            id: "sess-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
        viewModel.boundSessionIDs = [first.id: "sess-1", second.id: "sess-1"]

        // When
        let reused = viewModel.chat(for: second, agent: agent)

        // Then
        XCTAssertTrue(reused === openChat)
    }

    func test_chat_newConversation_passesNoSessionAndTheChatTakesTheConversationsID() {
        // Given
        let sut = makeSUT()
        let conversation = Conversation(title: "Fresh", modelId: "kagent:default/reviewer")

        // When
        let chat = sut.chat(for: conversation, agent: Self.agents[0])

        // Then: its first message creates the session, and its transcript is mirrored locally.
        XCTAssertNil(chat.session)
        XCTAssertEqual(chat.conversationID, conversation.id)
    }

    // MARK: - Tests — The stream cap

    func test_streamCap_closesTheOldestChatWhenAFourthStarts() async throws {
        // Given: four conversations, each opened as its own chat.
        let viewModel = makeOpenChats()
        var chats: [KagentChatSession] = []
        for index in 0..<4 {
            let conversation = Conversation(
                id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
            )
            let chat = viewModel.chat(for: conversation, agent: agent)
            chat.engine.session = KagentSessionSummary(
                id: "sess-\(index)", agentID: "kagent/coder", name: "Coder", state: .ready,
                updatedAt: nil, failureMessage: nil
            )
            chat.engine.phase = .streaming
            chat.engine.taskID = "task-\(index)"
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

    // MARK: - Tests - session change

    func test_send_sessionChanged_dropsTheOpenChats_andForwardsSignedOutToEach() {
        // Given: each agent's chat is open in its own conversation, on the session it was given.
        let sut = makeSUT(makeChat: { agent, _, conversation in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), conversation: conversation)
        })
        let chats = Self.agents.map { agent in
            sut.chat(for: Conversation(title: agent.name, modelId: "kagent:\(agent.id)"), agent: agent)
        }
        XCTAssertEqual(sut.openChats.count, Self.agents.count)
        XCTAssertTrue(chats.allSatisfy { $0.session != nil })

        // When
        sut.send(.sessionChanged)

        // Then: the chats of the session that ended are gone, and each was told its session ended.
        XCTAssertTrue(sut.openChats.isEmpty)
        XCTAssertTrue(chats.allSatisfy { $0.session == nil })

        // When a conversation is opened in the new session.
        let conversation = Conversation(title: "Reviewer", modelId: "kagent:\(Self.agents[0].id)")
        let reopened = sut.chat(for: conversation, agent: Self.agents[0])

        // Then: it is a chat of the new session, not the one that was dropped.
        XCTAssertTrue(chats.allSatisfy { reopened !== $0 })
        XCTAssertEqual(reopened.conversationID, conversation.id)
    }

    func test_send_sessionChanged_closesTheStreamOfAChatStillStreaming() async {
        // Given: an open chat streaming over a held-open stream.
        let chatRepository = ScriptedA2ARepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, conversation in
            Self.makeChat(
                agent: agent, session: Self.session(agentID: agent.id), conversation: conversation,
                repository: chatRepository
            )
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "task-9:a" }

        // When
        sut.send(.sessionChanged)

        // Then: the stream closes, the session is dropped, and the run is left to the server.
        XCTAssertNil(chat.session)
        XCTAssertTrue(chatRepository.isClientStreamCancelled)
        XCTAssertEqual(chatRepository.recordedCancelledRuns, [])
        XCTAssertTrue(chat.blocks.isEmpty)
    }

    // MARK: - Tests - repository of the session

    func test_send_viewAppeared_whenSignedOut_buildsNoRepositoryAndAsksNothing() async {
        // Given
        let repository = ScriptedA2ARepository()
        var builds = 0
        let sut = makeSUT(makeRepository: {
            builds += 1
            return repository
        }, isSignedIn: false)

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(builds, 0)
        XCTAssertEqual(repository.recordedCalls, [])
    }

    func test_send_viewAppeared_againInTheSameSession_keepsItsRepository() async {
        // Given
        let repository = ScriptedA2ARepository()
        var builds = 0
        let sut = makeSUT(makeRepository: {
            builds += 1
            return repository
        })
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then: the sessions are read again, from the repository built for this session.
        XCTAssertEqual(builds, 1)
        XCTAssertEqual(repository.recordedCalls.filter { $0 == "listSessions" }.count, 2)
    }

    func test_send_sessionChanged_newSession_reconcilesFromANewRepository() async {
        // Given: the sessions of the server that was signed in when the app came up.
        let previous = ScriptedA2ARepository()
        let current = ScriptedA2ARepository()
        var repositories: [any KagentRepository] = [previous, current]
        let sut = makeSUT(makeRepository: { repositories.removeFirst() })
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // When: the user signed out and in again, possibly to another server.
        sut.send(.sessionChanged)
        await sut.settleHistoryReconciliation()

        // Then: the previous server is not asked again, and the new one is.
        XCTAssertEqual(previous.recordedCalls.filter { $0 == "listSessions" }.count, 1)
        XCTAssertEqual(current.recordedCalls.filter { $0 == "listSessions" }.count, 1)
        XCTAssertTrue(repositories.isEmpty)
    }

    // MARK: - Tests - scene events

    func test_send_sceneEvents_reachEveryOpenChat() {
        // Given
        let sut = makeSUT()
        let chats = Self.agents.map { agent in
            sut.chat(for: Conversation(title: "Chat", modelId: "kagent:\(agent.id)"), agent: agent)
        }

        // When
        sut.send(.sceneEnteredBackground)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [false, false])

        // When
        sut.send(.sceneBecameActive)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [true, true])
    }

    // MARK: - Tests — Activity

    func test_activity_reportsTheRunningOrWaitingStateOfAnOpenChat() async throws {
        // Given
        let viewModel = makeOpenChats()
        let conversation = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let chat = viewModel.chat(for: conversation, agent: agent)
        chat.engine.session = KagentSessionSummary(
            id: "sess-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
        chat.engine.taskID = "task-1"
        chat.engine.phase = .streaming

        // When / Then: a running turn reports working with its task.
        let running = viewModel.activity(agentID: "kagent/coder", session: "sess-1")
        XCTAssertEqual(running?.state, .working)
        XCTAssertEqual(running?.taskIDs, ["task-1"])

        // A parked turn reports input-required.
        chat.engine.phase = .idle
        chat.engine.pendingQuestion = KagentQuestionRequest(
            id: "req-1", taskID: "task-1",
            questions: [KagentQuestion(prompt: "Which?", choices: [], allowsMultiple: false)]
        )
        let waiting = viewModel.activity(agentID: "kagent/coder", session: "sess-1")
        XCTAssertEqual(waiting?.state, .inputRequired)

        // An idle chat with no open chat on the session reports nothing.
        chat.engine.pendingQuestion = nil
        XCTAssertNil(viewModel.activity(agentID: "kagent/coder", session: "sess-2"))
    }

    func test_activity_anOpenChatStreamingThatSession_isWorkingWithItsTask() async {
        // Given: the server is asked nothing; the open chat is streaming a turn that named its task.
        let chatRepository = ScriptedA2ARepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "task-1:a" }

        // Then: the turn's task is named by its id, so a stop can cancel it.
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: Self.sessionID),
            KagentActiveSession(sessionID: Self.sessionID, state: .working, taskIDs: ["task-1"])
        )
    }

    func test_activity_anOpenChatWaitingForAnAnswer_isInputRequired() async {
        // Given: the open chat is parked on a question.
        let chatRepository = ScriptedA2ARepository()
        chatRepository.willStream(events: [.taskStarted(id: "task-1"), .questionAsked(KagentTurnFixtures.request)])
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Asking", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Ask me"))
        chat.send(.sendTapped)
        await waitUntil { chat.isWaitingForAnswer }

        // Then
        let shown = sut.activity(agentID: Self.agents[0].id, session: Self.sessionID)
        XCTAssertEqual(shown, KagentActiveSession(sessionID: Self.sessionID, state: .inputRequired))
        XCTAssertEqual(shown?.isRunning, false)
    }

    func test_activity_noOpenChatHoldsTheSession_isNil() {
        // Given: one agent's chat is open on its session.
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id))
        })
        _ = sut.chat(
            for: Conversation(title: "Reviewer", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        XCTAssertEqual(sut.openChats.count, 1)

        // When / Then: a session nobody opened, even for the agent whose chat is open.
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: "unopened-session"))

        // When / Then: the open session under another agent's id.
        XCTAssertNil(sut.activity(agentID: Self.agents[1].id, session: Self.sessionID))

        // When / Then: another agent, none of whose chats is open.
        XCTAssertNil(sut.activity(agentID: Self.agents[1].id, session: "unopened-session"))
    }

    func test_activity_anOpenChatHoldingAnotherSession_isNilForTheOneItDoesNotHold() {
        // Given: an agent with a chat open on one session, and not on another.
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(
                agent: agent, session: Self.session(id: "another-session", agentID: agent.id),
                repository: ScriptedA2ARepository()
            )
        })
        _ = sut.chat(
            for: Conversation(title: "Reviewer", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )

        // When / Then
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
    }

    func test_activity_anOpenChatThatIsIdle_isNil() {
        // Given: an open chat on its session, with nothing running or waiting.
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id))
        })
        let chat = sut.chat(
            for: Conversation(title: "Reviewer", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        XCTAssertEqual(chat.session?.id, Self.sessionID)
        XCTAssertFalse(chat.isTurnActive)

        // When / Then
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
    }

    func test_activity_afterSessionChanged_theDroppedChatsSessionIsNoLongerRunning() async {
        // Given: an open chat streaming a turn.
        let chatRepository = ScriptedA2ARepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "task-1:a" }
        XCTAssertNotNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))

        // When
        sut.send(.sessionChanged)

        // Then
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
    }

    // MARK: - Tests — Dropping and reconciling

    func test_dropChatsRemovesTheAgentsChats() async throws {
        // Given
        let viewModel = makeOpenChats()
        let conversation = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let chat = viewModel.chat(for: conversation, agent: agent)
        chat.engine.session = KagentSessionSummary(
            id: "sess-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
        chat.engine.phase = .streaming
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

    // MARK: - Helpers

    private static let agents = [
        KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer"),
        KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    ]

    private static let sessionID = "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7"

    private static func session(id: String = sessionID, agentID: String) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: agentID, name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    private static func makeChat(
        agent: KagentAgentSummary,
        session: KagentSessionSummary? = nil,
        conversation: Conversation? = nil,
        repository: ScriptedA2ARepository = ScriptedA2ARepository()
    ) -> KagentChatSession {
        let engine = A2ATurnEngine(
            agentID: agent.id, session: session, conversation: conversation, repository: repository,
            settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
        return KagentChatSession(
            ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
        )
    }

    /// The owner over doubles, so no test builds a client for a real server or touches the real
    /// conversation store.
    private func makeSUT(
        makeRepository: KagentOpenChatsViewModel.MakeRepository? = nil,
        makeChat: KagentOpenChatsViewModel.MakeChat? = nil,
        isSignedIn: Bool = true,
        signInID: String? = nil
    ) -> KagentOpenChatsViewModel {
        KagentOpenChatsViewModel(
            makeRepository: makeRepository ?? { ScriptedA2ARepository() },
            makeChat: makeChat ?? { agent, _, conversation in
                Self.makeChat(agent: agent, conversation: conversation)
            },
            isSignedIn: { isSignedIn },
            signInID: { signInID },
            conversationRepository: conversationsRepository,
            connectivity: FakeConnectivity()
        )
    }

    private func makeOpenChats(
        repository: FakeKagentRepository? = nil,
        signInID: String? = nil
    ) -> KagentOpenChatsViewModel {
        KagentOpenChatsViewModel(
            makeRepository: { repository ?? FakeKagentRepository(sessions: []) },
            makeChat: { agent, session, conversation in
                let engine = KagentChatViewModel(
                    agent: agent, session: session, conversation: conversation,
                    conversationRepository: self.conversationsRepository
                )
                return KagentChatSession(
                    ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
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

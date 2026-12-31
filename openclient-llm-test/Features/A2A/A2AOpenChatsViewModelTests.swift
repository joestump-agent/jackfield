//
//  A2AOpenChatsViewModelTests.swift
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
/// context the agents hold a local conversation and binding.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class A2AOpenChatsViewModelTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var conversationsRepository: MockConversationRepository!
    var agent: A2AAgentSummary!

    // MARK: - Setup

    override func setUp() async throws {
        conversationsRepository = MockConversationRepository()
        agent = A2AAgentSummary(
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
        openChat.engine.session = A2AContextSummary(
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

        // Then: its first message is sent with no context, which the server names in reply, and
        // its transcript is mirrored locally.
        XCTAssertNil(chat.session)
        XCTAssertEqual(chat.conversationID, conversation.id)
    }

    // MARK: - Tests — The stream cap

    func test_streamCap_closesTheOldestChatWhenAFourthStarts() async throws {
        // Given: four conversations, each opened as its own chat.
        let viewModel = makeOpenChats()
        var chats: [AgentChatSession] = []
        for index in 0..<4 {
            let conversation = Conversation(
                id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
            )
            let chat = viewModel.chat(for: conversation, agent: agent)
            chat.engine.session = A2AContextSummary(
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
        XCTAssertEqual(A2AOpenChatsViewModel.maximumStreamingChats, 3)
        XCTAssertEqual(viewModel.streamingChats.count, 3)
        XCTAssertFalse(viewModel.streamingChats.contains { $0.chat === chats[0] })
        XCTAssertTrue(chats[0].needsResume)
    }

    // MARK: - Tests — Activity

    func test_activity_reportsTheRunningOrWaitingStateOfAnOpenChat() async throws {
        // Given
        let viewModel = makeOpenChats()
        let conversation = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let chat = viewModel.chat(for: conversation, agent: agent)
        chat.engine.session = A2AContextSummary(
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
            events: [.taskStarted(id: "task-1", contextID: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agent: agent), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "task-1/a" }

        // Then: the turn's task is named by its id, so a stop can cancel it.
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: Self.sessionID),
            A2AActiveContext(sessionID: Self.sessionID, state: .working, taskIDs: ["task-1"])
        )
    }

    func test_activity_anOpenChatWaitingForAnAnswer_isInputRequired() async {
        // Given: the open chat is parked on a question. The stream says so before it ends: one that
        // closes without a state is a lost turn, whose reload would drop the question.
        let chatRepository = ScriptedA2ARepository()
        chatRepository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "task-1"), .questionAsked(KagentTurnFixtures.request),
            .finished(.inputRequired)
        ])
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agent: agent), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Asking", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Ask me"))
        chat.send(.sendTapped)
        await waitUntil { chat.isWaitingForAnswer }

        // Then
        let shown = sut.activity(agentID: Self.agents[0].id, session: Self.sessionID)
        XCTAssertEqual(shown, A2AActiveContext(sessionID: Self.sessionID, state: .inputRequired))
        XCTAssertEqual(shown?.isRunning, false)
    }

    func test_activity_noOpenChatHoldsTheSession_isNil() {
        // Given: one agent's chat is open on its session.
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agent: agent))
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
                agent: agent, session: Self.session(id: "another-session", agent: agent),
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
            Self.makeChat(agent: agent, session: Self.session(agent: agent))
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
            events: [.taskStarted(id: "task-1", contextID: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agent: agent), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "task-1/a" }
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
        chat.engine.session = A2AContextSummary(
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
        // Given: the server holds a context this device has no conversation for.
        let repository = ScriptedA2ARepository()
        repository.willList(sessions: [
            A2AContextSummary(
                id: "sess-1", agentID: "kagent/coder", name: "Coder session", state: .ready,
                updatedAt: Date(timeIntervalSince1970: 100), failureMessage: nil
            ),
        ])
        let viewModel = makeOpenChats(repository: repository, signInID: "sign-in-1")

        // When
        viewModel.send(.viewAppeared)
        await viewModel.settleHistoryReconciliation()

        // Then: the context gained a conversation under the agent's model id and a binding,
        // which names the context rather than a session: an A2A context is the session.
        let conversation = try XCTUnwrap(conversationsRepository.conversations.first)
        XCTAssertEqual(conversation.title, "Coder session")
        XCTAssertEqual(conversation.modelId, Conversation.agentModelID(for: "kagent/coder"))
        let binding = try XCTUnwrap(conversationsRepository.agentBindings.first)
        XCTAssertEqual(binding.conversationId, conversation.id)
        XCTAssertEqual(binding.agentID, "kagent/coder")
        XCTAssertEqual(binding.contextID, "sess-1")
        XCTAssertNil(binding.sessionID)
        XCTAssertEqual(binding.signInID, "sign-in-1")
    }

    func test_reconcile_deletesTheConversationOfASessionTheServerDropped() async throws {
        // Given: a binding names a session under this sign-in, but the server holds no sessions.
        let conversationID = UUID()
        conversationsRepository.conversations = [
            Conversation(
                id: conversationID, title: "Old", modelId: Conversation.agentModelID(for: "kagent/coder")
            )
        ]
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: conversationID, agentID: "kagent/coder", sessionID: "sess-gone",
                contextID: "sess-gone", signInID: "sign-in-1"
            )
        ]
        let repository = ScriptedA2ARepository()
        repository.willList(sessions: [])
        let viewModel = makeOpenChats(repository: repository, signInID: "sign-in-1")

        // When
        viewModel.send(.viewAppeared)
        await viewModel.settleHistoryReconciliation()

        // Then: the conversation of the dropped session is gone.
        XCTAssertEqual(conversationsRepository.deletedIds, [conversationID])
    }

    func test_sessionChanged_cancelsAReconcileStillInFlight() async throws {
        // Given: a reconcile in flight, waiting on the server's task listing.
        let repository = ScriptedA2ARepository()
        repository.willHoldListTasks()
        let viewModel = makeOpenChats(repository: repository)
        viewModel.send(.viewAppeared)
        await waitUntil { repository.recordedCalls.filter({ $0 == "listTasks" }).count == 1 }

        // When: the session changes while the reconcile is in flight.
        viewModel.send(.sessionChanged)
        repository.releaseListTasks()
        await viewModel.settleHistoryReconciliation()
        // The first reconcile is not the task settled above, and it notes its cancelled listing as
        // it unwinds.
        await waitUntil {
            repository.recordedCancelledListTasks == 1
                && repository.recordedCalls.filter({ $0 == "listTasks" }).count == 2
        }

        // Then: the first reconcile was cancelled in flight, and the second one ran.
        XCTAssertEqual(repository.recordedCancelledListTasks, 1)
        XCTAssertEqual(repository.recordedCalls.filter({ $0 == "listTasks" }).count, 2)
    }

    // MARK: - Helpers

    static let agents = [
        A2AAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer"),
        A2AAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    ]

    static let sessionID = "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7"

    static func session(id: String = sessionID, agent: A2AAgentSummary) -> A2AContextSummary {
        A2AContextSummary(
            id: id, agentID: agent.id, name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    static func makeChat(
        agent: A2AAgentSummary,
        session: A2AContextSummary? = nil,
        conversation: Conversation? = nil,
        repository: ScriptedA2ARepository = ScriptedA2ARepository()
    ) -> AgentChatSession {
        let engine = A2ATurnEngine(
            agent: agent, session: session, conversation: conversation, a2aRepository: repository,
            settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
        return AgentChatSession(
            ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
        )
    }

    /// The owner over doubles, so no test builds a client for a real server or touches the real
    /// conversation store.
    func makeSUT(
        makeRepositories: A2AOpenChatsViewModel.MakeRepositories? = nil,
        makeChat: A2AOpenChatsViewModel.MakeChat? = nil,
        isSignedIn: Bool = true,
        signInID: String? = nil
    ) -> A2AOpenChatsViewModel {
        A2AOpenChatsViewModel(
            makeRepositories: makeRepositories ?? { [.scripted(ScriptedA2ARepository(), agentID: "kagent/coder")] },
            makeChat: makeChat ?? { agent, _, conversation in
                Self.makeChat(agent: agent, conversation: conversation)
            },
            isSignedIn: { isSignedIn },
            signInID: { signInID },
            conversationRepository: conversationsRepository,
            connectivity: FakeConnectivity()
        )
    }

    func makeOpenChats(
        repository: ScriptedA2ARepository = ScriptedA2ARepository(),
        signInID: String? = nil
    ) -> A2AOpenChatsViewModel {
        A2AOpenChatsViewModel(
            makeRepositories: { [.scripted(repository, agentID: "kagent/coder")] },
            makeChat: { agent, session, conversation in
                let engine = A2ATurnEngine(
                    agent: agent, session: session, conversation: conversation,
                    a2aRepository: ScriptedA2ARepository(),
                    conversationRepository: self.conversationsRepository
                )
                return AgentChatSession(
                    ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
                )
            },
            isSignedIn: { true },
            signInID: { signInID },
            conversationRepository: conversationsRepository,
            connectivity: FakeConnectivity()
        )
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

// MARK: - Doubles

/// A connectivity monitor whose stream stays silent.
private final class FakeConnectivity: A2AConnectivityMonitoring, @unchecked Sendable {
    let events: AsyncStream<A2AConnectivityEvent>
    private let continuation: AsyncStream<A2AConnectivityEvent>.Continuation

    init() {
        var continuation: AsyncStream<A2AConnectivityEvent>.Continuation!
        events = AsyncStream<A2AConnectivityEvent> { continuation = $0 }
        self.continuation = continuation
    }

    func start() {}
    func stop() { continuation.finish() }
}

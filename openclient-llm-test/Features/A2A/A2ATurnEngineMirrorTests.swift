//
//  KagentChatMirrorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The local mirror: a finished turn writes its transcript into the device's conversation store,
/// the binding names the session and the context, and a chat that opens before the server answers
/// rebuilds its rows from what the store holds.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class KagentChatMirrorTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var transport: MockA2ATransport!
    private var conversationsRepository: MockConversationRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready,
        updatedAt: nil, failureMessage: nil
    )
    private let otherSession = KagentSessionSummary(
        id: "8A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D", agentID: "kagent/coder", name: "Earlier", state: .ready,
        updatedAt: nil, failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        repository.willCreate(session: session)
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-mirror.test")!)
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        transport = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_mirroredMessages_mapsTheBlocksIntoTheTranscript() async throws {
        // Given: a transcript with a user message, a thought, a reply with usage, and a tool row.
        let viewModel = makeViewModel(a2a: false)
        viewModel.blocks = [
            .userMessage(id: "m1", text: "Hello", sentAt: Date(timeIntervalSince1970: 100)),
            .thought(id: "art-1/thought", text: "Weighing the options"),
            .tool(KagentChatToolRow(
                id: "art-1/0",
                activity: KagentToolActivity(
                    id: "art-1/0", callID: "call-1", name: "get_weather",
                    arguments: #"{"city":"Paris"}"#, response: #"{"temp":18}"#
                )
            )),
            .agentText(
                id: "art-1", text: "It is 18°.", isStreaming: false, sentAt: Date(timeIntervalSince1970: 110),
                usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)
            ),
        ]

        // When
        let messages = viewModel.mirroredMessages()

        // Then
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[0].role, .user)
        XCTAssertEqual(messages[0].content, "Hello")
        XCTAssertEqual(messages[1].role, .assistant)
        XCTAssertEqual(messages[1].toolCalls?.first?.function.name, "get_weather")
        XCTAssertEqual(messages[2].role, .tool)
        XCTAssertEqual(messages[2].content, #"{"temp":18}"#)
        XCTAssertEqual(messages[2].toolName, "get_weather")
        XCTAssertEqual(messages[3].role, .assistant)
        XCTAssertEqual(messages[3].content, "It is 18°.")
        XCTAssertEqual(messages[3].reasoningContent, "Weighing the options")
        XCTAssertEqual(messages[3].tokenUsage?.totalTokens, 7)
    }

    func test_seedBlocksFromMirror_rebuildsTheRowsFromTheStoredConversation() async throws {
        // Given: a conversation whose transcript holds a user message, a tool call with its
        // result, and the reply that ends the turn.
        let conversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"),
            messages: [
                ChatMessage(role: .user, content: "Hello", timestamp: Date(timeIntervalSince1970: 100)),
                ChatMessage(
                    role: .assistant, content: "", timestamp: Date(timeIntervalSince1970: 101),
                    toolCalls: [ToolCall(
                        id: "call-1", type: "function",
                        function: ToolCallFunction(name: "get_weather", arguments: #"{"city":"Paris"}"#)
                    )]
                ),
                ChatMessage(
                    role: .tool, content: #"{"temp":18}"#, timestamp: Date(timeIntervalSince1970: 102),
                    toolCallId: "call-1", toolName: "get_weather"
                ),
                ChatMessage(role: .assistant, content: "It is 18°.", timestamp: Date(timeIntervalSince1970: 103)),
            ]
        )
        let viewModel = makeViewModel(a2a: false, conversation: conversation)

        // When
        viewModel.seedBlocksFromMirror()

        // Then
        XCTAssertEqual(viewModel.blocks.count, 3)
        guard case .tool(let row) = viewModel.blocks[1] else {
            return XCTFail("Expected a tool row, got \(viewModel.blocks[1])")
        }
        XCTAssertEqual(row.activity.response, #"{"temp":18}"#)
        XCTAssertEqual(row.resultID, conversation.messages[2].id.uuidString)
    }

    func test_adoptMirroredConversation_movesTheChatOntoTheKeptConversation() async throws {
        // Given
        let viewModel = makeViewModel(a2a: false)
        let kept = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        var targetsChanged = 0
        viewModel.onTargetChanged = { targetsChanged += 1 }

        // When
        viewModel.adoptMirroredConversation(kept)

        // Then
        XCTAssertEqual(viewModel.conversationID, kept.id)
        XCTAssertEqual(targetsChanged, 1)
        // Adopting the conversation the chat is already on moves nothing.
        viewModel.adoptMirroredConversation(kept)
        XCTAssertEqual(targetsChanged, 1)
    }

    func test_persistMirror_savesTheConversationAndTheBinding() async throws {
        // Given: a chat on the A2A path with a session and a settled turn.
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed"))))
        let viewModel = makeViewModel(a2a: true)
        viewModel.blocks = [
            .userMessage(id: "m1", text: "Hello", sentAt: Date(timeIntervalSince1970: 100)),
            .agentText(id: "art-1", text: "Hi.", isStreaming: false),
        ]
        viewModel.settledTaskID = A2AFixtures.taskID

        // When
        await viewModel.persistMirror()

        // Then: the conversation holds the transcript under the agent's model id, and the
        // binding names the context the turns run in.
        let saved = try XCTUnwrap(conversationsRepository.conversations.first)
        XCTAssertEqual(saved.modelId, Conversation.agentModelID(for: "kagent/coder"))
        XCTAssertEqual(saved.messages.count, 2)
        XCTAssertEqual(saved.title, "Coder")
        let binding = try XCTUnwrap(conversationsRepository.agentBindings.first)
        XCTAssertEqual(binding.conversationId, saved.id)
        XCTAssertEqual(binding.agentID, "kagent/coder")
        XCTAssertNil(binding.sessionID)
        XCTAssertEqual(binding.contextID, "ctx-1")
        XCTAssertEqual(binding.lastTaskID, A2AFixtures.taskID)
    }

    func test_persistMirror_adoptsTheBindingOfTheChatsOwnAgent() async throws {
        // Given: a chat with a session, and two conversations bound to the same context under
        // different agents — one device's conversation for the chat's own agent beside another
        // agent's.
        let viewModel = makeViewModel(a2a: true)
        let ownConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let otherConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "other/agent")
        )
        conversationsRepository.conversations = [otherConversation, ownConversation]
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: otherConversation.id, agentID: "other/agent", contextID: "ctx-1"
            ),
            ConversationAgentBinding(
                conversationId: ownConversation.id, agentID: "kagent/coder", contextID: "ctx-1"
            ),
        ]

        // When
        await viewModel.persistMirror()

        // Then: the chat adopts the conversation its own agent's binding names.
        XCTAssertEqual(viewModel.conversationID, ownConversation.id)
    }

    func test_persistMirror_onTheDirectPath_namesTheSessionInTheBinding() async throws {
        // Given: a chat on the direct kagent path, which has no A2A context of its own.
        let viewModel = makeViewModel(a2a: false)
        viewModel.blocks = [
            .userMessage(id: "m1", text: "Hello", sentAt: Date(timeIntervalSince1970: 100)),
        ]

        // When
        await viewModel.persistMirror()

        // Then
        let saved = try XCTUnwrap(conversationsRepository.conversations.first)
        XCTAssertEqual(saved.modelId, Conversation.kagentAgentModelID(for: "kagent/coder"))
        let binding = try XCTUnwrap(conversationsRepository.agentBindings.first)
        XCTAssertEqual(binding.sessionID, "ctx-1")
    }

    func test_persistMirror_reopenWithNothingNew_keepsTheRevision() async throws {
        // Given: a chat whose settled turn is mirrored once.
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed"))))
        let viewModel = makeViewModel(a2a: true)
        viewModel.blocks = [
            .userMessage(id: "m1", text: "Hello", sentAt: Date(timeIntervalSince1970: 100)),
            .agentText(id: "art-1", text: "Hi.", isStreaming: false),
        ]
        viewModel.settledTaskID = A2AFixtures.taskID
        await viewModel.persistMirror()
        let first = try XCTUnwrap(conversationsRepository.savedConversations.first)

        // When: the chat reopens and reads the same transcript back from the server.
        await viewModel.persistMirror()

        // Then: nothing new on the server leaves the conversation as it is, so this device's copy
        // does not win newest-wins sync over a richer one another device holds.
        let second = try XCTUnwrap(conversationsRepository.savedConversations.last)
        XCTAssertEqual(second.messages, first.messages)
        XCTAssertEqual(second.updatedAt, first.updatedAt)
    }

    // MARK: - Helpers

    private func makeSUT(session: KagentSessionSummary? = nil) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(), conversationRepository: conversationsRepository,
            isSignedIn: { true }
        )
    }

    /// A chat the Chats history opened: the row's conversation, and no session until its binding says one.
    private func makeRecentsChat(
        on conversation: Conversation,
        repository: any KagentRepository,
        session: KagentSessionSummary? = nil
    ) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, conversation: conversation, repository: repository,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: conversationsRepository, isSignedIn: { true }
        )
    }

    private func makeViewModel(a2a: Bool, conversation: Conversation? = nil) -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: "kagent", supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        let clientRepository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent,
            session: session,
            conversation: conversation,
            repository: nil,
            a2aRepository: a2a ? clientRepository : nil,
            conversationRepository: conversationsRepository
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

/// A repository double whose `getSession` answers with a scripted session, for the chat that
/// adopts the session its conversation is bound to.
private final class SessionResolvingKagentRepository: KagentRepository, @unchecked Sendable {
    private let inner: ScriptedA2ARepository
    private let session: KagentSessionSummary
    /// Whether `getSession` answers. A test clears it for a server that cannot be reached.
    var answers = true

    init(inner: ScriptedA2ARepository, session: KagentSessionSummary) {
        self.inner = inner
        self.session = session
    }

    func currentUser() async throws -> KagentUser { try await inner.currentUser() }
    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] {
        try await inner.listAgents(namespace: namespace)
    }
    func getAgent(id: String) async throws -> KagentAgentDetail { try await inner.getAgent(id: id) }
    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] {
        try await inner.listSessions(agentID: agentID)
    }
    func getSession(id: String) async throws -> KagentSessionSummary {
        guard answers else { throw KagentError.unavailable }
        return session
    }
    func deleteSession(id: String) async throws { try await inner.deleteSession(id: id) }
    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        try await inner.createSession(agentID: agentID, name: name)
    }
    func streamTurn(sessionID: String, agentID: String, text: String, messageID: String) async throws
        -> KagentTurnStream {
        try await inner.streamTurn(sessionID: sessionID, agentID: agentID, text: text, messageID: messageID)
    }
    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        try await inner.answerQuestion(sessionID: sessionID, agentID: agentID, request: request, answers: answers)
    }
    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        try await inner.subscribeToTurn(sessionID: sessionID, agentID: agentID, taskID: taskID)
    }
    @discardableResult
    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        try await inner.cancelTurn(sessionID: sessionID, agentID: agentID, taskID: taskID)
    }
    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        try await inner.loadTranscript(sessionID: sessionID, agentID: agentID)
    }
    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? {
        try await inner.latestTaskStatus(sessionID: sessionID, agentID: agentID, after: after)
    }
    func activeSessions(agentID: String) async throws -> [KagentActiveSession] {
        try await inner.activeSessions(agentID: agentID)
    }
}

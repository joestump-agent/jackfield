//
//  KagentChatMirrorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

@MainActor
final class KagentChatMirrorTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private var conversations: MockConversationRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready,
        updatedAt: nil, failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
        repository.willCreate(session: session)
        conversations = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        conversations = nil
        try await super.tearDown()
    }

    // MARK: - Mirror

    func test_turnEnd_mirrorsTheTranscriptIntoALocalConversation() async throws {
        // Given
        repository.willStream(events: [
            .taskStarted(id: KagentTurnFixtures.taskID),
            .thoughtAppended(id: "art-1/thought", text: "Thinking it over"),
            .textAppended(id: "art-1", text: "Here is the answer"),
            .toolCall(KagentToolActivity(
                id: "art-2/0", callID: "call-1", name: "search", arguments: "{}", response: nil
            )),
            .toolResult(KagentToolActivity(
                id: "art-2/1", callID: "call-1", name: "search", arguments: "{}", response: "found it"
            )),
            .usageReported(TokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15)),
            .finished(.completed)
        ])
        let sut = makeSUT()

        // When
        sut.send(.draftChanged("Hi there"))
        sut.send(.sendTapped)
        await waitUntil { !conversations.conversations.isEmpty }

        // Then
        let conversation = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(conversation.id, sut.conversationID)
        XCTAssertEqual(conversation.modelId, "kagent:kagent/coder")
        XCTAssertEqual(conversation.title, "Drafting")
        XCTAssertEqual(conversation.messages.map(\.role), [.user, .assistant, .assistant, .tool])
        XCTAssertEqual(conversation.messages[0].content, "Hi there")
        XCTAssertEqual(conversation.messages[1].content, "Here is the answer")
        XCTAssertEqual(conversation.messages[1].reasoningContent, "Thinking it over")
        XCTAssertEqual(
            conversation.messages[1].tokenUsage,
            TokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15)
        )
        XCTAssertEqual(conversation.messages[2].toolCalls?.first?.function.name, "search")
        XCTAssertEqual(conversation.messages[2].toolCalls?.first?.id, "call-1")
        XCTAssertEqual(conversation.messages[3].content, "\"found it\"")
        XCTAssertEqual(conversation.messages[3].toolCallId, "call-1")
        XCTAssertEqual(conversation.messages[3].toolName, "search")
        let binding = try XCTUnwrap(conversations.agentBindings.first)
        XCTAssertEqual(binding.conversationId, sut.conversationID)
        XCTAssertEqual(binding.agentID, agent.id)
        XCTAssertEqual(binding.sessionID, session.id)
        XCTAssertEqual(binding.lastTaskID, KagentTurnFixtures.taskID)
    }

    func test_secondTurn_replacesTheMirroredMessages() async throws {
        // Given
        repository.willStream(events: [.textAppended(id: "a", text: "One"), .finished(.completed)])
        let sut = makeSUT()
        sut.send(.draftChanged("First"))
        sut.send(.sendTapped)
        await waitUntil { !conversations.conversations.isEmpty }
        let firstMirror = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(firstMirror.messages.map(\.content), ["First", "One"])

        // When: a second turn lands on the same session.
        repository.willStream(events: [.textAppended(id: "b", text: "Two"), .finished(.completed)])
        sut.send(.draftChanged("Second"))
        sut.send(.sendTapped)
        await waitUntil { sut.blocks.count == 4 && conversations.savedConversations.count >= 2 }

        // Then: the copy holds the whole transcript, under the same conversation.
        let mirror = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(mirror.id, firstMirror.id)
        XCTAssertEqual(mirror.messages.map(\.content), ["First", "One", "Second", "Two"])
    }

    func test_transcriptReload_replacesTheMirroredMessages() async throws {
        // Given: the session holds a transcript the chat has never shown.
        repository.willLoad(
            transcript: [
                .message(id: "m1", role: .user, text: "Stored question"),
                .message(id: "m2", role: .agent, text: "Stored answer")
            ],
            for: session.id
        )
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { !conversations.conversations.isEmpty }

        // Then
        let conversation = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(conversation.messages.map(\.role), [.user, .assistant])
        XCTAssertEqual(conversation.messages.map(\.content), ["Stored question", "Stored answer"])
        let binding = try XCTUnwrap(conversations.agentBindings.first)
        XCTAssertEqual(binding.sessionID, session.id)
    }

    func test_openedFromRecents_adoptsTheSessionItsConversationIsBoundTo() async throws {
        // Given: a conversation whose binding names a session the server holds.
        let chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: session.id)
        ]
        let resolver = SessionResolvingKagentRepository(inner: repository, session: session)
        let sut = KagentChatViewModel(
            agent: agent, session: nil, conversation: chat, repository: resolver,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: self.conversations, isSignedIn: { true }
        )

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.session != nil }

        // Then: the chat shows the bound session under the recents conversation.
        XCTAssertEqual(sut.session, session)
        XCTAssertEqual(sut.conversationID, chat.id)
        await waitUntil { conversations.savedConversations.contains { $0.id == chat.id } }
        let saved = try XCTUnwrap(conversations.conversations.first(where: { $0.id == chat.id }))
        XCTAssertEqual(saved.modelId, "kagent:kagent/coder")
    }

    // MARK: - Helpers

    private func makeSUT(session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(), conversationRepository: conversations,
            isSignedIn: { true }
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
    private let inner: ScriptedKagentRepository
    private let session: KagentSessionSummary

    init(inner: ScriptedKagentRepository, session: KagentSessionSummary) {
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
    func getSession(id: String) async throws -> KagentSessionSummary { session }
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

@MainActor
final class KagentAgentsTabHistoryTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private var conversations: MockConversationRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
        repository.willList(agents: [agent])
        conversations = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        conversations = nil
        try await super.tearDown()
    }

    // MARK: - Reconciliation

    func test_load_givesEveryServerSessionAConversationAndBinding() async throws {
        // Given
        repository.willList(sessions: [
            KagentSessionSummary(
                id: "s1", agentID: agent.id, name: "First", state: .ready, updatedAt: nil, failureMessage: nil
            ),
            KagentSessionSummary(
                id: "s2", agentID: agent.id, name: "Second", state: .ready, updatedAt: nil, failureMessage: nil
            )
        ])
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { conversations.conversations.count == 2 }
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(Set(conversations.conversations.map(\.title)), ["First", "Second"])
        XCTAssertTrue(conversations.conversations.allSatisfy { $0.modelId == "kagent:kagent/coder" })
        XCTAssertEqual(Set(conversations.agentBindings.map(\.sessionID)), ["s1", "s2"])
        XCTAssertEqual(
            Set(conversations.agentBindings.map(\.conversationId)),
            Set(conversations.conversations.map(\.id))
        )
        XCTAssertEqual(conversations.agentBindings.allSatisfy { $0.agentID == agent.id }, true)
    }

    func test_reconcile_dropsTheConversationOfASessionTheServerNoLongerHolds() async throws {
        // Given: a conversation bound to a session that is gone from the server.
        repository.willList(sessions: [])
        let chat = Conversation(title: "Gone", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: "gone-session")
        ]
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { !conversations.deletedIds.isEmpty }

        // Then
        XCTAssertEqual(conversations.deletedIds, [chat.id])
    }

    func test_reconcile_updatesTheBindingWhenTheServerNamesTheAgentsAgent() async throws {
        // Given: a binding that predates the server naming the session's agent.
        repository.willList(sessions: [
            KagentSessionSummary(
                id: "s1", agentID: agent.id, name: "First", state: .ready, updatedAt: nil, failureMessage: nil
            )
        ])
        let chat = Conversation(title: "First", modelId: "kagent:old/agent")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: "old/agent", sessionID: "s1")
        ]
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { conversations.agentBindings.first?.agentID == agent.id }

        // Then: the binding names the server's agent, and no second conversation is made.
        XCTAssertEqual(conversations.agentBindings.first?.agentID, agent.id)
        XCTAssertEqual(conversations.conversations.count, 1)
    }

    // MARK: - Chats per session

    func test_chat_keepsOneChatPerSessionAndOneUnsavedNewChatPerAgent() {
        // Given
        let sut = makeSUT()
        let firstSession = KagentSessionSummary(
            id: "s1", agentID: agent.id, name: "First", state: .ready, updatedAt: nil, failureMessage: nil
        )
        let secondSession = KagentSessionSummary(
            id: "s2", agentID: agent.id, name: "Second", state: .ready, updatedAt: nil, failureMessage: nil
        )

        // When
        let first = sut.chat(for: agent, session: firstSession)
        let firstAgain = sut.chat(for: agent, session: firstSession)
        let second = sut.chat(for: agent, session: secondSession)
        let fresh = sut.chat(for: agent)

        // Then
        XCTAssertTrue(first === firstAgain)
        XCTAssertFalse(first === second)
        XCTAssertFalse(fresh === first)
        XCTAssertNil(fresh.session)
    }

    func test_streamCap_fourChatsStream_closesTheOldestWithoutStoppingItsRun() async throws {
        // Given: four sessions of one agent, each chat streaming over a held-open stream.
        let repositories = (0..<4).map { _ in ScriptedKagentRepository() }
        let sut = KagentAgentsTabViewModel(
            makeRepository: { repositories[0] },
            makeChat: { agent, session in
                let index = (Int(session?.id ?? "") ?? 1) - 1
                let chatRepository = repositories[index]
                chatRepository.willCreate(session: session)
                chatRepository.willStream(
                    events: [.textAppended(id: "a", text: "streaming"), .finished(.completed)],
                    keepingStreamOpen: true
                )
                return KagentChatViewModel(
                    agent: agent, session: session, repository: chatRepository,
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    isSignedIn: { true }
                )
            },
            isSignedIn: { true },
            connectivity: MockKagentConnectivityMonitor()
        )
        let sessions = (1...4).map { number in
            KagentSessionSummary(
                id: "\(number)", agentID: agent.id, name: "Chat \(number)", state: .ready, updatedAt: nil,
                failureMessage: nil
            )
        }
        let chats = sessions.map { session in
            let chat = sut.chat(for: agent, session: session)
            chat.send(.draftChanged("go"))
            chat.send(.sendTapped)
            return chat
        }

        // When: all four begin streaming, over the cap of three.
        await waitUntil { chats.filter({ $0.isTurnActive }).count == 3 }

        // Then: exactly one chat had its stream closed, and its run was not stopped.
        let closed = chats.filter { !$0.isTurnActive }
        XCTAssertEqual(closed.count, 1)
        let closedChat = try XCTUnwrap(closed.first)
        let closedRepository = repositories[(Int(closedChat.session?.id ?? "") ?? 1) - 1]
        XCTAssertTrue(closedRepository.recordedCancelledRuns.isEmpty)
        XCTAssertTrue(closedRepository.isClientStreamCancelled)
    }

    // MARK: - Helpers

    private func makeSUT() -> KagentAgentsTabViewModel {
        KagentAgentsTabViewModel(
            makeRepository: { self.repository },
            makeChat: { agent, session in
                KagentChatViewModel(
                    agent: agent, session: session, repository: ScriptedKagentRepository(),
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    conversationRepository: self.conversations, isSignedIn: { true }
                )
            },
            isSignedIn: { true },
            conversationRepository: conversations,
            connectivity: MockKagentConnectivityMonitor()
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

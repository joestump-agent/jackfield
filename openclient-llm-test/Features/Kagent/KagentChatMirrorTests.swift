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
    private let otherSession = KagentSessionSummary(
        id: "8A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D", agentID: "kagent/coder", name: "Earlier", state: .ready,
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
        await waitUntil { conversations.conversations.first?.messages.count == 4 }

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
        await waitUntil { conversations.conversations.first?.messages.count == 2 }
        let firstMirror = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(firstMirror.messages.map(\.content), ["First", "One"])

        // When: a second turn lands on the same session.
        repository.willStream(events: [.textAppended(id: "b", text: "Two"), .finished(.completed)])
        sut.send(.draftChanged("Second"))
        sut.send(.sendTapped)
        await waitUntil { sut.blocks.count == 4 && conversations.conversations.first?.messages.count == 4 }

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
        await waitUntil { conversations.conversations.first?.messages.count == 2 }

        // Then
        let conversation = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(conversation.messages.map(\.role), [.user, .assistant])
        XCTAssertEqual(conversation.messages.map(\.content), ["Stored question", "Stored answer"])
        let binding = try XCTUnwrap(conversations.agentBindings.first)
        XCTAssertEqual(binding.sessionID, session.id)
    }

    func test_openedFromRecents_adoptsTheSessionItsConversationIsBoundTo() async throws {
        // Given: a conversation whose binding names a session the server holds, with a stored
        // transcript, which is what the chat writes into the conversation.
        let chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: session.id)
        ]
        repository.willLoad(
            transcript: [
                .message(id: "m1", role: .user, text: "Stored question"),
                .message(id: "m2", role: .agent, text: "Stored answer")
            ],
            for: session.id
        )
        let resolver = SessionResolvingKagentRepository(inner: repository, session: session)
        let sut = makeRecentsChat(on: chat, repository: resolver)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.session != nil }

        // Then: the chat shows the bound session under the recents conversation.
        XCTAssertEqual(sut.session, session)
        XCTAssertEqual(sut.conversationID, chat.id)
        XCTAssertFalse(sut.awaitsBoundSession)
        await waitUntil { conversations.conversations.first { $0.id == chat.id }?.messages.count == 2 }
        let saved = try XCTUnwrap(conversations.conversations.first(where: { $0.id == chat.id }))
        XCTAssertEqual(saved.modelId, "kagent:kagent/coder")
        XCTAssertEqual(saved.messages.map(\.content), ["Stored question", "Stored answer"])
    }

    func test_openedOffline_showsTheMirroredTranscript() async throws {
        // Given: a chat opened from recents whose binding names a session the server does not answer for.
        var chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        chat.messages = [
            ChatMessage(role: .user, content: "Hi there", timestamp: .now),
            ChatMessage(
                role: .assistant, content: "Here is the answer", reasoningContent: "Thinking it over",
                timestamp: .now, tokenUsage: TokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15)
            ),
            ChatMessage(
                role: .assistant, content: "", timestamp: .now,
                toolCalls: [ToolCall(
                    id: "call-1", type: "function", function: ToolCallFunction(name: "search", arguments: "{}")
                )]
            ),
            ChatMessage(role: .tool, content: "found it", timestamp: .now, toolCallId: "call-1", toolName: "search")
        ]
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: session.id)
        ]
        let resolver = SessionResolvingKagentRepository(inner: repository, session: session)
        resolver.answers = false
        let sut = makeRecentsChat(on: chat, repository: resolver)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.blocks.count == 4 && !sut.isResolvingBoundSession }

        // Then: the rows come from the local mirror until the server answers.
        guard case .userMessage(_, let userText, _) = sut.blocks[0] else {
            return XCTFail("The first row is the user's message")
        }
        XCTAssertEqual(userText, "Hi there")
        guard case .thought(_, let thoughtText) = sut.blocks[1] else {
            return XCTFail("The reply's reasoning is a thought row")
        }
        XCTAssertEqual(thoughtText, "Thinking it over")
        guard case .agentText(_, let answerText, _, _, let usage) = sut.blocks[2] else {
            return XCTFail("The reply is a text row")
        }
        XCTAssertEqual(answerText, "Here is the answer")
        XCTAssertEqual(usage, TokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15))
        guard case .tool(let row) = sut.blocks[3] else {
            return XCTFail("The tool call is a row")
        }
        XCTAssertEqual(row.activity.name, "search")
        XCTAssertEqual(row.activity.arguments, "{}")
        XCTAssertEqual(row.activity.response, "found it")
    }

    func test_serverTranscript_replacesTheSeededRows() async throws {
        // Given: a chat with a mirror and a server transcript, opened with its session.
        var chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        chat.messages = [ChatMessage(role: .user, content: "Old mirror text")]
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: session.id)
        ]
        repository.willLoad(
            transcript: [
                .message(id: "m1", role: .user, text: "Stored question"),
                .message(id: "m2", role: .agent, text: "Stored answer")
            ],
            for: session.id
        )
        let resolver = SessionResolvingKagentRepository(inner: repository, session: session)
        let sut = makeRecentsChat(on: chat, repository: resolver, session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded && sut.blocks.count == 2 }

        // Then: the server's rows replace the mirror's.
        XCTAssertEqual(sut.blocks.map(\.text), ["Stored question", "Stored answer"])
    }

    // MARK: - One conversation per session

    func test_newChatInPlace_leavesTheOldConversationWithTheOldSession() async throws {
        // Given: a chat that finished a turn, so that it has a conversation bound to its session.
        repository.willStream(events: [.textAppended(id: "a", text: "One"), .finished(.completed)])
        let sut = makeSUT()
        sut.send(.draftChanged("First"))
        sut.send(.sendTapped)
        await waitUntil { conversations.conversations.first?.messages.count == 2 }
        let firstConversation = try XCTUnwrap(conversations.conversations.first)

        // When: New Chat in place, then a turn under a session the server makes for it.
        sut.send(.newChatTapped)
        XCTAssertNotEqual(sut.conversationID, firstConversation.id)
        repository.willCreate(session: otherSession)
        repository.willStream(events: [.textAppended(id: "b", text: "Two"), .finished(.completed)])
        sut.send(.draftChanged("Second"))
        sut.send(.sendTapped)
        await waitUntil {
            conversations.conversations.first { $0.id == sut.conversationID }?.messages.count == 2
        }

        // Then: the old conversation keeps its transcript and its session, and the new chat has its own.
        let old = try XCTUnwrap(conversations.conversations.first { $0.id == firstConversation.id })
        XCTAssertEqual(old.messages.map(\.content), ["First", "One"])
        let new = try XCTUnwrap(conversations.conversations.first { $0.id != firstConversation.id })
        XCTAssertEqual(new.messages.map(\.content), ["Second", "Two"])
        XCTAssertEqual(new.id, sut.conversationID)
        XCTAssertEqual(
            Set(conversations.agentBindings.compactMap(\.sessionID)), [session.id, otherSession.id]
        )
    }

    func test_selectingAnotherSession_writesIntoThatSessionsOwnConversation() async throws {
        // Given: a chat with a conversation bound to one session.
        repository.willStream(events: [.textAppended(id: "a", text: "One"), .finished(.completed)])
        let sut = makeSUT()
        sut.send(.draftChanged("First"))
        sut.send(.sendTapped)
        await waitUntil { conversations.conversations.first?.messages.count == 2 }
        let firstConversation = try XCTUnwrap(conversations.conversations.first)

        // When: the History sheet opens another session in the same chat.
        repository.willLoad(transcript: [.message(id: "m-1", role: .agent, text: "Earlier")], for: otherSession.id)
        sut.send(.sessionSelected(otherSession))
        await waitUntil { conversations.conversations.count == 2 }

        // Then: that session's transcript goes into a conversation of its own.
        let earlier = try XCTUnwrap(conversations.conversations.first { $0.id != firstConversation.id })
        XCTAssertEqual(earlier.id, sut.conversationID)
        XCTAssertEqual(earlier.messages.map(\.content), ["Earlier"])
        let old = try XCTUnwrap(conversations.conversations.first { $0.id == firstConversation.id })
        XCTAssertEqual(old.messages.map(\.content), ["First", "One"])
        let bound = Dictionary(conversations.agentBindings.compactMap { binding in
            binding.sessionID.map { ($0, binding.conversationId) }
        }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(bound[session.id], firstConversation.id)
        XCTAssertEqual(bound[otherSession.id], earlier.id)
    }

    // MARK: - A bound session that cannot be read

    func test_recentsChat_whoseBoundSessionIsNotRead_cannotSendUntilTheServerAnswers() async throws {
        // Given: a recents row whose binding names a session the server does not answer for.
        var chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        chat.messages = [ChatMessage(role: .user, content: "Hi there", timestamp: .now)]
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: session.id)
        ]
        let resolver = SessionResolvingKagentRepository(inner: repository, session: session)
        resolver.answers = false
        let sut = makeRecentsChat(on: chat, repository: resolver)

        // When: the user writes before the lookup, and sends after it failed.
        sut.send(.draftChanged("Still there?"))
        XCTAssertFalse(sut.canSend)
        sut.send(.viewAppeared)
        await waitUntil { sut.blocks.count == 1 && !sut.isResolvingBoundSession }
        sut.send(.sendTapped)

        // Then: the send waits, and no session is made under the old transcript.
        XCTAssertTrue(sut.awaitsBoundSession)
        XCTAssertFalse(sut.canSend)
        XCTAssertNil(sut.session)
        XCTAssertFalse(repository.recordedCalls.contains("createSession"))

        // When: the server answers the next time the chat is in front.
        resolver.answers = true
        sut.send(.viewAppeared)
        await waitUntil { sut.session != nil }

        // Then
        XCTAssertFalse(sut.awaitsBoundSession)
        XCTAssertEqual(sut.conversationID, chat.id)
    }

    func test_recentsChat_whoseBoundSessionIsGone_sendsIntoANewSessionUnderTheConversation() async throws {
        // Given: a recents row bound to a session the server no longer holds.
        var chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        chat.messages = [ChatMessage(role: .user, content: "Hi", timestamp: .now)]
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: "gone-session")
        ]
        repository.willStream(events: [.textAppended(id: "a", text: "One"), .finished(.completed)])
        let sut = makeRecentsChat(on: chat, repository: repository)

        // When
        sut.send(.viewAppeared)
        await waitUntil { !sut.isResolvingBoundSession }
        XCTAssertFalse(sut.awaitsBoundSession)
        sut.send(.draftChanged("Again"))
        XCTAssertTrue(sut.canSend)
        sut.send(.sendTapped)
        await waitUntil { sut.mirroredConversation?.messages.count == 3 }

        // Then: the conversation keeps its transcript and names the session the send made.
        XCTAssertEqual(sut.conversationID, chat.id)
        XCTAssertEqual(sut.mirroredConversation?.messages.map(\.content), ["Hi", "Again", "One"])
        XCTAssertEqual(conversations.agentBindings.first?.sessionID, session.id)
    }

    // MARK: - The mirror's base

    func test_mirrorSave_anotherWriterGotThereFirst_isWrittenOverTheStoredConversation() async throws {
        // Given: a chat whose stored conversation another writer changed after the chat's base.
        var chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        chat.messages = [ChatMessage(role: .user, content: "Hi", timestamp: .now)]
        var stored = chat
        stored.isPinned = true
        conversations.conversations = [stored]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: session.id)
        ]
        conversations.saveError = CloudSyncError.staleConversationRevision
        conversations.refusedSaves = 1
        repository.willLoad(
            transcript: [.message(id: "m1", role: .user, text: "Hi"), .message(id: "m2", role: .agent, text: "Hello")],
            for: session.id
        )
        let sut = makeRecentsChat(on: chat, repository: repository, session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { conversations.conversations.first?.messages.count == 2 }

        // Then: what the store holds is the base, so the other writer's pin stays and the transcript lands.
        let saved = try XCTUnwrap(conversations.conversations.first)
        XCTAssertTrue(saved.isPinned)
        XCTAssertEqual(saved.messages.map(\.content), ["Hi", "Hello"])
        XCTAssertEqual(conversations.savedConversations.count, 1)
    }

    func test_writingTheSameTranscriptAgain_keepsTheTimesOfTheToolMessages() async throws {
        // Given: a turn with a tool call, which the server gives no time of its own.
        repository.willStream(events: [
            .taskStarted(id: "task-1"),
            .toolCall(KagentToolActivity(
                id: "art-2/0", callID: "call-1", name: "search", arguments: "{}", response: nil
            )),
            .toolResult(KagentToolActivity(
                id: "art-2/1", callID: "call-1", name: "search", arguments: "{}", response: "found it"
            )),
            .finished(.completed)
        ])
        let sut = makeSUT()
        sut.send(.draftChanged("Look"))
        sut.send(.sendTapped)
        await waitUntil {
            sut.mirroredConversation?.messages.count == 3 && conversations.conversations.count == 1
        }
        let written = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(written.messages.filter { $0.role == .tool }.count, 1)

        // When: the same transcript is written again from what was written before.
        let again = sut.mirroredMessages()

        // Then: every message is as it was, tool messages included.
        XCTAssertEqual(again, written.messages)
    }

    // MARK: - Helpers

    private func makeSUT(session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(), conversationRepository: conversations,
            isSignedIn: { true }
        )
    }

    /// A chat the Chats history opened: the row's conversation, and no session until its binding says one.
    private func makeRecentsChat(
        on conversation: Conversation,
        repository: any KagentRepository,
        session: KagentSessionSummary? = nil
    ) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, conversation: conversation, repository: repository,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: conversations, isSignedIn: { true }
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
    /// Whether `getSession` answers. A test clears it for a server that cannot be reached.
    var answers = true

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

@MainActor
final class KagentOpenChatsHistoryTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private var conversations: MockConversationRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
        conversations = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        conversations = nil
        try await super.tearDown()
    }

    // MARK: - Reconciliation

    func test_send_viewAppeared_givesEveryServerSessionAConversationAndBinding() async {
        // Given
        repository.willList(sessions: [session("s1", name: "First"), session("s2", name: "Second")])
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(Set(conversations.conversations.map(\.title)), ["First", "Second"])
        XCTAssertTrue(conversations.conversations.allSatisfy { $0.modelId == "kagent:kagent/coder" })
        XCTAssertEqual(Set(conversations.agentBindings.map(\.sessionID)), ["s1", "s2"])
        XCTAssertEqual(
            Set(conversations.agentBindings.map(\.conversationId)),
            Set(conversations.conversations.map(\.id))
        )
        XCTAssertTrue(conversations.agentBindings.allSatisfy { $0.agentID == agent.id })
    }

    func test_send_viewAppeared_aSessionTheServerDeleted_makesNoConversationForIt() async {
        // Given
        repository.willList(sessions: [session("s1", name: "Gone", state: .deleted)])
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertTrue(conversations.conversations.isEmpty)
        XCTAssertTrue(conversations.agentBindings.isEmpty)
    }

    func test_reconcile_dropsTheConversationOfASessionTheServerNoLongerHolds() async {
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
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(conversations.deletedIds, [chat.id])
    }

    func test_reconcile_aBindingThatNamesNoSession_keepsItsConversation() async {
        // Given: an agent conversation whose first message was never sent.
        repository.willList(sessions: [])
        let chat = Conversation(title: "Unsent", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat]
        conversations.agentBindings = [ConversationAgentBinding(conversationId: chat.id, agentID: agent.id)]
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(conversations.conversations, [chat])
        XCTAssertTrue(conversations.deletedIds.isEmpty)
    }

    func test_reconcile_updatesTheBindingWhenTheServerNamesTheSessionsAgent() async {
        // Given: a binding that predates the server naming the session's agent.
        repository.willList(sessions: [session("s1", name: "First")])
        let chat = Conversation(title: "First", modelId: "kagent:old/agent")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: "old/agent", sessionID: "s1")
        ]
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then: the binding names the server's agent, and no second conversation is made.
        XCTAssertEqual(conversations.agentBindings.first?.agentID, agent.id)
        XCTAssertEqual(conversations.conversations.count, 1)
    }

    func test_send_sessionChanged_reconcilesTheNewServersSessions() async {
        // Given: the app came up signed in to a server that holds nothing.
        let next = ScriptedKagentRepository()
        next.willList(sessions: [session("s1", name: "Elsewhere")])
        var repositories: [any KagentRepository] = [repository, next]
        let sut = makeSUT(makeRepository: { repositories.removeFirst() })
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()
        XCTAssertTrue(conversations.conversations.isEmpty)

        // When: the user signed in again, to the server that holds a session.
        sut.send(.sessionChanged)
        await sut.settleHistoryReconciliation()

        // Then: a session started elsewhere shows up in recents.
        XCTAssertEqual(conversations.conversations.map(\.title), ["Elsewhere"])
        XCTAssertTrue(repositories.isEmpty)
    }

    func test_send_viewAppeared_whenSignedOut_reconcilesNothing() async {
        // Given
        repository.willList(sessions: [session("s1", name: "First")])
        let sut = makeSUT(isSignedIn: false)

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(repository.recordedCalls, [])
        XCTAssertTrue(conversations.conversations.isEmpty)
    }

    // MARK: - Stream cap

    func test_streamCap_fourConversationsStream_closesTheOldestWithoutStoppingItsRun() async throws {
        // Given: four conversations of one agent, each on its own session and streaming over a
        // held-open stream.
        var chatRepositories: [UUID: ScriptedKagentRepository] = [:]
        var sessions: [UUID: KagentSessionSummary] = [:]
        let sut = makeSUT(makeChat: { agent, session, conversation in
            // The view model passes no session to a new chat: the chat factory gives it one.
            _ = session
            let number = sessions.count + 1
            let ownSession = KagentSessionSummary(
                id: "\(number)", agentID: agent.id, name: "Chat \(number)", state: .ready, updatedAt: nil,
                failureMessage: nil
            )
            sessions[conversation.id] = ownSession
            let chatRepository = ScriptedKagentRepository()
            chatRepository.willStream(
                events: [.textAppended(id: "a", text: "streaming"), .finished(.completed)], keepingStreamOpen: true
            )
            chatRepositories[conversation.id] = chatRepository
            return KagentChatViewModel(
                agent: agent, session: ownSession, conversation: conversation, repository: chatRepository,
                settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                isSignedIn: { true }
            )
        })
        XCTAssertEqual(KagentOpenChatsViewModel.maximumStreamingChats, 3)
        let chats = (1...4).map { number in
            let chat = sut.chat(
                for: Conversation(title: "Chat \(number)", modelId: "kagent:\(agent.id)"), agent: agent
            )
            chat.send(.draftChanged("go"))
            chat.send(.sendTapped)
            return chat
        }

        // When: all four begin streaming, over the cap of three.
        await waitUntil { chats.filter({ $0.isTurnActive }).count == 3 }

        // Then: the first chat had its stream closed, and its run was not stopped.
        XCTAssertTrue(chats.dropFirst().allSatisfy { $0.isTurnActive })
        let closedChat = try XCTUnwrap(chats.first)
        XCTAssertFalse(closedChat.isTurnActive)
        let closedRepository = try XCTUnwrap(chatRepositories[closedChat.conversationID])
        XCTAssertTrue(closedRepository.recordedCancelledRuns.isEmpty)
        XCTAssertTrue(closedRepository.isClientStreamCancelled)
    }

    // MARK: - Helpers

    private func session(_ id: String, name: String, state: KagentSessionState = .ready) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: agent.id, name: name, state: state, updatedAt: nil, failureMessage: nil
        )
    }

    private func makeSUT(
        makeRepository: KagentOpenChatsViewModel.MakeRepository? = nil,
        makeChat: KagentOpenChatsViewModel.MakeChat? = nil,
        isSignedIn: Bool = true
    ) -> KagentOpenChatsViewModel {
        KagentOpenChatsViewModel(
            makeRepository: makeRepository ?? { [unowned self] in self.repository },
            makeChat: makeChat ?? { agent, session, _ in
                KagentChatViewModel(
                    agent: agent, session: session, repository: ScriptedKagentRepository(),
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    conversationRepository: self.conversations, isSignedIn: { true }
                )
            },
            isSignedIn: { isSignedIn },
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

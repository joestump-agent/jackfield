//
//  A2AOpenChatsHistoryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

@MainActor
final class A2AOpenChatsHistoryTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var conversations: MockConversationRepository!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let signIn = "https://kagent.example|user-1"

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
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
        XCTAssertTrue(conversations.conversations.allSatisfy { $0.modelId == "a2a:kagent/coder" })
        XCTAssertEqual(Set(conversations.agentBindings.compactMap(\.contextID)), ["s1", "s2"])
        XCTAssertEqual(
            Set(conversations.agentBindings.map(\.conversationId)),
            Set(conversations.conversations.map(\.id))
        )
        XCTAssertTrue(conversations.agentBindings.allSatisfy { $0.agentID == agent.id })
        XCTAssertTrue(conversations.agentBindings.allSatisfy { $0.signInID == signIn })
    }

    func test_send_viewAppeared_aSessionTheServerDeleted_makesNoConversationForIt() async {
        // Given: an A2A server has no deleted context to list: a context that was deleted is
        // simply not among the tasks its listing groups into contexts.
        repository.willList(sessions: [])
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertTrue(conversations.conversations.isEmpty)
        XCTAssertTrue(conversations.agentBindings.isEmpty)
    }

    func test_reconcile_dropsTheConversationOfASessionTheServerNoLongerHolds() async {
        // Given: a conversation bound, under this sign-in, to a session that is gone from the server.
        repository.willList(sessions: [])
        let chat = Conversation(title: "Gone", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: chat.id, agentID: agent.id, sessionID: "gone-session", signInID: signIn
            )
        ]
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(conversations.deletedIds, [chat.id])
    }

    func test_reconcile_anAgentThatCannotBeAsked_keepsTheConversationsOfItsLegacySessions() async {
        // Given: a conversation bound by its legacy session, and an agent whose server cannot be
        // asked, so its sessions are missing from the live set; and a conversation of an agent that
        // answers, bound to a session that agent no longer holds.
        let down = ScriptedA2ARepository()
        down.willFailListTasks(with: .transportFailure)
        repository.willList(sessions: [])
        let reachableChat = Conversation(title: "Dropped", modelId: "kagent:kagent/coder")
        let chat = Conversation(title: "Gone", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat, reachableChat]
        conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: chat.id, agentID: "kagent/other", sessionID: "legacy-session", signInID: signIn
            ),
            ConversationAgentBinding(
                conversationId: reachableChat.id, agentID: self.agent.id, sessionID: "gone-session", signInID: signIn
            )
        ]
        let sut = makeSUT(makeRepositories: {
            [.scripted(self.repository, agentID: self.agent.id), .scripted(down, agentID: "kagent/other")]
        })

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then: the conversation stays, and the session a reachable agent no longer holds still
        // takes its conversation.
        XCTAssertEqual(conversations.deletedIds, [reachableChat.id])
        XCTAssertEqual(conversations.conversations, [chat])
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
        let next = ScriptedA2ARepository()
        next.willList(sessions: [session("s1", name: "Elsewhere")])
        var repositories: [ScriptedA2ARepository] = [repository, next]
        let sut = makeSUT(makeRepositories: { [.scripted(repositories.removeFirst(), agentID: self.agent.id)] })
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

    func test_send_viewAppeared_overAStructRepository_givesTheServersSessionsConversations() async {
        // Given: the client's repository is a struct, as it is for every saved agent in the app,
        // so a reconcile that tells its own repositories apart by object identity reads the
        // answer as stale and writes nothing.
        let listing = StructListingRepository(tasks: ScriptedA2AFixtures.tasks(for: [session("s1", name: "First")]))
        let sut = makeSUT(makeRepositories: {
            [A2AOpenChatsViewModel.AgentRepository(agentID: self.agent.id, repository: listing)]
        })

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(conversations.conversations.map(\.title), ["First"])
        XCTAssertEqual(conversations.agentBindings.compactMap(\.contextID), ["s1"])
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
        var chatRepositories: [UUID: ScriptedA2ARepository] = [:]
        var sessions: [UUID: A2AContextSummary] = [:]
        let store = try XCTUnwrap(conversations)
        let sut = makeSUT(makeChat: { agent, session, conversation in
            // The view model passes no session to a new chat: the chat factory gives it one.
            _ = session
            let number = sessions.count + 1
            let ownSession = A2AContextSummary(
                id: "\(number)", agentID: agent.id, name: "Chat \(number)", state: .ready, updatedAt: nil,
                failureMessage: nil
            )
            sessions[conversation.id] = ownSession
            let chatRepository = ScriptedA2ARepository()
            chatRepository.willStream(
                events: [.textAppended(id: "a", text: "streaming"), .finished(.completed)], keepingStreamOpen: true
            )
            chatRepositories[conversation.id] = chatRepository
            let engine = A2ATurnEngine(
                agent: agent, session: ownSession, conversation: conversation, a2aRepository: chatRepository,
                settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                conversationRepository: store, isSignedIn: { true }
            )
            return AgentChatSession(
                ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
            )
        })
        XCTAssertEqual(A2AOpenChatsViewModel.maximumStreamingChats, 3)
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

    private func session(_ id: String, name: String, state: A2AContextState = .ready) -> A2AContextSummary {
        A2AContextSummary(
            id: id, agentID: agent.id, name: name, state: state, updatedAt: nil, failureMessage: nil
        )
    }

    private func makeSUT(
        makeRepositories: A2AOpenChatsViewModel.MakeRepositories? = nil,
        makeChat: A2AOpenChatsViewModel.MakeChat? = nil,
        isSignedIn: Bool = true
    ) -> A2AOpenChatsViewModel {
        A2AOpenChatsViewModel(
            makeRepositories: makeRepositories ?? { [.scripted(self.repository, agentID: self.agent.id)] },
            makeChat: makeChat ?? { agent, session, conversation in
                let engine = A2ATurnEngine(
                    agent: agent, session: session, conversation: conversation,
                    a2aRepository: ScriptedA2ARepository(),
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    conversationRepository: self.conversations, isSignedIn: { true }
                )
                return AgentChatSession(
                    ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
                )
            },
            isSignedIn: { isSignedIn },
            signInID: { [signIn] in signIn },
            conversationRepository: conversations,
            connectivity: MockA2AConnectivityMonitor()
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

/// An `A2ARepository` that is a struct, as the client's is, and answers a task listing with the
/// tasks it was given. Every other call is one the agent does not support.
nonisolated struct StructListingRepository: A2ARepository {
    let tasks: [A2ATask]

    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] { tasks }
    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult { throw A2AError.unsupportedOperation }
    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream { throw A2AError.unsupportedOperation }
    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream { throw A2AError.unsupportedOperation }
    func subscribeToTask(id: String) async throws -> A2ATurnStream { throw A2AError.unsupportedOperation }
    func getTask(id: String, historyLength: Int?) async throws -> A2ATask { throw A2AError.unsupportedOperation }
    @discardableResult
    func cancelTask(id: String) async throws -> A2ATask { throw A2AError.unsupportedOperation }
}

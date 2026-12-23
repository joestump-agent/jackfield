//
//  ConversationListAgentChatTests+Reconcile.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// MARK: - Reconcile Reload

extension ConversationListAgentChatTests {
    // MARK: - One conversation per context

    func test_reload_twoConversationsOfOneContext_keepTheOneWithTheMostMessages() async throws {
        // Given: two conversations bound to the same context of one agent — what two devices each
        // give the context before their agent ids agree.
        let kept = Conversation(
            title: "Kept",
            modelId: Conversation.agentModelID(for: "agent-coder"),
            messages: [
                ChatMessage(role: .user, content: "Plan a route"),
                ChatMessage(role: .assistant, content: "The shortest route is ready."),
            ]
        )
        let removed = Conversation(title: "Removed", modelId: Conversation.agentModelID(for: "agent-coder"))
        loadConversations.result = .success([kept, removed])
        syncConversations.result = .synchronized
        conversationsRepository.conversations = [kept, removed]
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: kept.id, agentID: "agent-coder", contextID: "ctx-1"),
            ConversationAgentBinding(conversationId: removed.id, agentID: "agent-coder", contextID: "ctx-1")
        ]
        let a2a = GatedStubA2ARepository(tasks: [Self.a2aTask(id: "t1", context: "ctx-1", state: .completed)])
        let sut = makeSUT(a2aRepository: a2a)

        // When
        sut.send(.viewAppeared)
        await waitUntil { !sut.agentContextChats.isEmpty }
        await settle()

        // Then: the conversation with the most messages stays and the other goes, with its
        // binding, as the kagent reconcile does for sessions.
        XCTAssertTrue(conversationsRepository.deletedIds.contains(removed.id))
        XCTAssertEqual(conversationsRepository.conversations.count, 1)
        XCTAssertTrue(conversationsRepository.conversations.contains { $0.id == kept.id })
        XCTAssertTrue(conversationsRepository.agentBindings.contains { $0.conversationId == kept.id })
    }

    // MARK: - Reconcile Reload

    func test_reload_reconcileFindsNothingNew_readsTheAgentOnceAndStops() async throws {
        // Given: an agent chat already bound to the only context its agent returns, so the
        // reconcile has no conversation to create.
        let agentChat = Conversation(title: "Agent chat", modelId: Conversation.agentModelID(for: "agent-coder"))
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "agent-coder", sessionID: nil, contextID: "ctx-1"
            )
        ]
        let a2a = GatedStubA2ARepository(tasks: [Self.a2aTask(id: "t1", context: "ctx-1", state: .completed)])
        let sut = makeSUT(a2aRepository: a2a)
        await appearAndSettle(sut)
        await waitUntil { !sut.agentContextChats.isEmpty }
        await settle()
        let reads = a2a.listTasksCallCount

        // When: nothing else happens.
        await settle()

        // Then: a reconcile that created nothing announces nothing, so the list does not reload
        // and read every agent again. Before the fix each reconcile posted
        // .conversationDidUpdate, the list reloaded on it, and the reload reconciled again: an
        // endless ListTasks loop against every agent for as long as an agent chat was in recents.
        XCTAssertEqual(a2a.listTasksCallCount, reads)
        XCTAssertLessThanOrEqual(reads, 2)
    }

    func test_reload_firstTurnBindsTheContextDuringListTasks_doesNotDuplicateTheConversation() async throws {
        // Given: an agent chat bound to a context its agent returns, and a second context the
        // agent returns that no conversation binds yet. The agent's read is slow enough for the
        // open chat's first turn to bind the second context while it runs.
        let agentChat = Conversation(title: "Agent chat", modelId: Conversation.agentModelID(for: "agent-coder"))
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "agent-coder", sessionID: nil, contextID: "ctx-0"
            )
        ]
        let gate = TestAsyncGate()
        let a2a = GatedStubA2ARepository(
            tasks: [
                Self.a2aTask(id: "t1", context: "ctx-0", state: .completed),
                Self.a2aTask(id: "t2", context: "ctx-1", state: .completed)
            ],
            gate: gate
        )
        let sut = makeSUT(a2aRepository: a2a)
        sut.updateLoadedState(ConversationListViewModel.LoadedState(conversations: [agentChat]))

        // When: the list reads the agent, and while it does, the chat's first turn binds the
        // second context to its open conversation.
        sut.reloadAgentChatsState()
        await waitUntil { a2a.listTasksCallCount > 0 }
        let bound = Conversation(
            title: "Bound during the read", modelId: Conversation.agentModelID(for: "agent-coder")
        )
        _ = try await conversationsRepository.save(bound)
        try await conversationsRepository.saveAgentBinding(
            ConversationAgentBinding(conversationId: bound.id, agentID: "agent-coder", contextID: "ctx-1")
        )
        await gate.open()
        await settle()

        // Then: the reconcile read the bindings again after the slow read, so the context the
        // binding now names is skipped instead of getting a second conversation.
        XCTAssertEqual(conversationsRepository.savedConversations.map(\.id), [bound.id])
        XCTAssertEqual(sut.agentBindings[agentChat.id]?.contextID, "ctx-0")
    }

    /// Shows the list and waits for its first load to run to the end: the local read, the iCloud
    /// sync and the reload after it, then the model fetch. A delete sent before the reload lands
    /// races it: the mock reads the chat back and the reload puts the deleted row back in the list.
    func appearAndSettle(_ sut: ConversationListViewModel) async {
        var modelsFetched = false
        fetchModels.onExecute = { modelsFetched = true }
        sut.send(.viewAppeared)
        await waitUntil { modelsFetched }
        fetchModels.onExecute = nil
    }
}

/// An A2A repository that answers one scripted `ListTasks`, optionally after a gate the test opens.
@MainActor
final class GatedStubA2ARepository: A2ARepository {
    let tasks: [A2ATask]
    private let gate: TestAsyncGate?

    init(tasks: [A2ATask], gate: TestAsyncGate? = nil) {
        self.tasks = tasks
        self.gate = gate
    }

    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult {
        throw StubError()
    }

    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        throw StubError()
    }

    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        throw StubError()
    }

    func subscribeToTask(id: String) async throws -> A2ATurnStream {
        throw StubError()
    }

    func getTask(id: String, historyLength: Int?) async throws -> A2ATask {
        throw StubError()
    }

    nonisolated(unsafe) private(set) var listTasksCallCount = 0

    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        listTasksCallCount += 1
        if let gate { await gate.wait() }
        return tasks
    }

    func cancelTask(id: String) async throws -> A2ATask {
        throw StubError()
    }
}

struct StubError: Error {}

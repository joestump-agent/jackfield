//
//  ConversationListAgentChatTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import XCTest
@testable import openclient_llm

@MainActor
final class ConversationListAgentChatTests: XCTestCase {
    // MARK: - Properties

    private var loadConversations: MockLoadConversationsUseCase!
    private var deleteConversation: MockDeleteConversationUseCase!
    private var pinConversation: MockPinConversationUseCase!
    private var updateTags: MockUpdateConversationTagsUseCase!
    private var renameConversation: MockRenameConversationUseCase!
    private var fetchModels: MockFetchModelsUseCase!
    private var syncConversations: MockSyncConversationsUseCase!
    private var exportBackup: MockExportBackupUseCase!
    private var importConversations: MockImportConversationsUseCase!
    private var folders: ListFolderStoreDouble!
    private var kagentRepository: ScriptedKagentRepository!
    private var conversationsRepository: MockConversationRepository!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        loadConversations = MockLoadConversationsUseCase()
        deleteConversation = MockDeleteConversationUseCase()
        pinConversation = MockPinConversationUseCase()
        updateTags = MockUpdateConversationTagsUseCase()
        renameConversation = MockRenameConversationUseCase()
        fetchModels = MockFetchModelsUseCase()
        syncConversations = MockSyncConversationsUseCase()
        exportBackup = MockExportBackupUseCase()
        importConversations = MockImportConversationsUseCase()
        folders = ListFolderStoreDouble()
        kagentRepository = ScriptedKagentRepository()
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        loadConversations = nil
        deleteConversation = nil
        pinConversation = nil
        updateTags = nil
        renameConversation = nil
        fetchModels = nil
        syncConversations = nil
        exportBackup = nil
        importConversations = nil
        folders = nil
        kagentRepository = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - Running state

    func test_reload_asksRunningStateOnlyForTheAgentsTheListHoldsChatsWith() async throws {
        // Given: two agents' chats in recents, and one model chat beside them.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        let otherAgentChat = Conversation(title: "Other agent chat", modelId: "kagent:other/reviewer")
        let modelChat = Conversation(title: "Model chat", modelId: "gpt-5")
        loadConversations.result = .success([agentChat, otherAgentChat, modelChat])
        syncConversations.result = .synchronized
        kagentRepository.willList(sessions: [
            KagentSessionSummary(
                id: "s1", agentID: "kagent/coder", name: "Agent chat", state: .creating,
                updatedAt: nil, failureMessage: nil
            ),
            KagentSessionSummary(
                id: "s2", agentID: "other/reviewer", name: "Other agent chat", state: .ready,
                updatedAt: nil, failureMessage: nil
            )
        ])
        kagentRepository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "s1", state: .working, taskIDs: ["t1"])],
            for: "kagent/coder"
        )
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1"),
            ConversationAgentBinding(conversationId: otherAgentChat.id, agentID: "other/reviewer", sessionID: "s2")
        ]
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { !sut.agentSessions.isEmpty && sut.agentActivity.count == 2 }

        // Then: each chat knows its session, and running state was asked per agent in the list.
        XCTAssertEqual(sut.agentBindings[agentChat.id]?.sessionID, "s1")
        XCTAssertEqual(sut.agentSession(for: agentChat)?.id, "s1")
        XCTAssertEqual(sut.agentSession(for: otherAgentChat)?.id, "s2")
        XCTAssertEqual(sut.agentSession(for: modelChat), nil)
        XCTAssertEqual(Set(kagentRepository.recordedActiveSessionAgentIDs), ["kagent/coder", "other/reviewer"])
        XCTAssertEqual(sut.agentActivity(for: agentChat)?.sessionID, "s1")
        XCTAssertEqual(sut.agentActivity["kagent/coder"]?.first?.state, .working)
        XCTAssertEqual(sut.agentSession(for: agentChat)?.lifecycleBadge, KagentSessionState.creating.displayName)
    }

    func test_reload_withoutAgentChats_clearsTheAgentState() async throws {
        // Given
        loadConversations.result = .success([Conversation(modelId: "gpt-5")])
        syncConversations.result = .synchronized
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.agentBindings.isEmpty && !kagentRepository.recordedCalls.contains("listSessions") }

        // Then: nothing was asked of the kagent server for a list with no agent chats.
        XCTAssertTrue(sut.agentSessions.isEmpty)
        XCTAssertTrue(sut.agentActivity.isEmpty)
    }

    func test_reload_theServerDoesNotAnswer_stillPublishesTheBindings() async throws {
        // Given: an agent chat whose binding is on the device, and a server that cannot be reached.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1")
        ]
        kagentRepository.willFailListSessions(with: .unavailable)
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.agentBindings[agentChat.id] != nil }

        // Then: a delete knows the session to delete, and no mark claims a session's state.
        XCTAssertEqual(sut.agentBindings[agentChat.id]?.sessionID, "s1")
        XCTAssertTrue(sut.agentSessions.isEmpty)
        XCTAssertTrue(sut.agentActivity.isEmpty)
    }

    func test_reload_aRunningStateReadThatFails_keepsTheLastAnswer() async throws {
        // Given: a first read that finds a session working.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1")
        ]
        kagentRepository.willList(sessions: [
            KagentSessionSummary(
                id: "s1", agentID: "kagent/coder", name: "Agent chat", state: .ready, updatedAt: nil,
                failureMessage: nil
            )
        ])
        kagentRepository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "s1", state: .working, taskIDs: ["t1"])],
            for: "kagent/coder"
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.agentActivity(for: agentChat)?.state == .working }

        // When: the next read of what is running fails.
        kagentRepository.willFailActiveSessions(agentID: "kagent/coder", with: .unavailable)
        NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
        await waitUntil { kagentRepository.recordedActiveSessionAgentIDs.count == 2 }
        await settle()

        // Then: the badge stays at the last answer the server gave, rather than saying nothing runs.
        XCTAssertEqual(sut.agentActivity(for: agentChat)?.state, .working)
    }

    func test_reload_aSessionListThatNamesASessionTwice_keepsItOnce() async throws {
        // Given: a session list that names one session twice.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1")
        ]
        let session = KagentSessionSummary(
            id: "s1", agentID: "kagent/coder", name: "Agent chat", state: .ready, updatedAt: nil,
            failureMessage: nil
        )
        kagentRepository.willList(sessions: [session, session])
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.agentBindings[agentChat.id] != nil && !sut.agentSessions.isEmpty }

        // Then: the list keeps the session once, and the row shows it.
        XCTAssertEqual(sut.agentSessions.count, 1)
        XCTAssertEqual(sut.agentSession(for: agentChat)?.id, "s1")
    }

    // MARK: - A2A running state per context

    func test_reload_readsA2ATasks_andDerivesTwoContextsOfOneAgentAsRunningEach() async throws {
        // Given: two conversations of one agent, bound to two contexts, and an A2A client that
        // lists a running task in each.
        let first = Conversation(title: "Context one", modelId: "kagent:kagent/coder")
        let second = Conversation(title: "Context two", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([first, second])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: first.id, agentID: "kagent/coder", sessionID: "s1", contextID: "c1"
            ),
            ConversationAgentBinding(
                conversationId: second.id, agentID: "kagent/coder", sessionID: "s2", contextID: "c2"
            )
        ]
        let a2a = StubA2ARepository(tasks: [
            Self.a2aTask(id: "t1", context: "c1", state: .working),
            Self.a2aTask(id: "t2", context: "c2", state: .working)
        ])
        let sut = makeSUT(a2aRepository: a2a)

        // When
        sut.send(.viewAppeared)
        await waitUntil { !sut.a2aContextActivity.isEmpty }

        // Then: each context reads as running on its own.
        XCTAssertEqual(sut.a2aContextActivity["c1"]?.kind, .running)
        XCTAssertEqual(sut.a2aContextActivity["c2"]?.kind, .running)
        XCTAssertEqual(sut.agentActivity(for: first)?.sessionID, "c1")
        XCTAssertEqual(sut.agentActivity(for: second)?.sessionID, "c2")
    }

    func test_reload_readsA2ATasks_andAWaitingContextReadsAsWaiting() async throws {
        // Given: one conversation bound to a context whose task parks on a question.
        let chat = Conversation(title: "Waiting", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([chat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: "kagent/coder", sessionID: "s1", contextID: "c1")
        ]
        let a2a = StubA2ARepository(tasks: [Self.a2aTask(id: "t1", context: "c1", state: .inputRequired)])
        let sut = makeSUT(a2aRepository: a2a)

        // When
        sut.send(.viewAppeared)
        await waitUntil { !sut.a2aContextActivity.isEmpty }

        // Then
        XCTAssertEqual(sut.a2aContextActivity["c1"]?.kind, .waiting)
        XCTAssertEqual(sut.agentActivity(for: chat)?.state, .inputRequired)
    }

    // MARK: - Delete

    func test_delete_agentChat_sendsDeleteSessionBeforeTheLocalDelete() async throws {
        // Given
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1")
        ]
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.agentBindings[agentChat.id] != nil }

        // When
        sut.send(.deleteConversation(agentChat.id))
        await waitUntil { deleteConversation.deletedIds == [agentChat.id] }

        // Then: the server's session goes with the chat, as the agent's session list does.
        XCTAssertEqual(kagentRepository.recordedDeletedSessionIDs, ["s1"])
        guard case .loaded(let loaded) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertTrue(loaded.conversations.isEmpty)
        XCTAssertNil(sut.agentBindings[agentChat.id])
    }

    func test_delete_agentChat_sessionAlreadyGone_countsAsDeleted() async throws {
        // Given: the server no longer holds the session.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        kagentRepository.willFailDeleteSession(with: KagentError.notFound)
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1")
        ]
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.agentBindings[agentChat.id] != nil }

        // When
        sut.send(.deleteConversation(agentChat.id))
        await waitUntil { deleteConversation.deletedIds == [agentChat.id] }

        // Then
        guard case .loaded(let loaded) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertTrue(loaded.conversations.isEmpty)
        XCTAssertNil(loaded.errorMessage)
    }

    func test_delete_agentChat_theListHasNotReadItsBinding_readsItFromTheDevice() async throws {
        // Given: the list read its bindings before the chat's was written, and a delete finds it.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { kagentRepository.recordedCalls.contains("listSessions") }
        XCTAssertNil(sut.agentBindings[agentChat.id])
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1")
        ]

        // When
        sut.send(.deleteConversation(agentChat.id))
        await waitUntil { deleteConversation.deletedIds == [agentChat.id] }

        // Then: the server's session goes with the chat all the same.
        XCTAssertEqual(kagentRepository.recordedDeletedSessionIDs, ["s1"])
    }

    // MARK: - Row content

    func test_row_namesItsTarget_andDatesIt() {
        // Given
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {}
        )
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        let modelChat = Conversation(title: "Model chat", modelId: "provider/gpt-5")

        // When / Then: the target by its last segment, then the date, on one line.
        XCTAssertTrue(sut.rowTargetLine(agentChat).hasPrefix("reviewer · "))
        XCTAssertTrue(sut.rowTargetLine(modelChat).hasPrefix("gpt-5 · "))
    }

    func test_agentRow_carriesTheLifecycleBadgeWhileNothingRuns() {
        // Given: a session that is still creating, with nothing running in it.
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {}
        )
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        sut.viewModel.agentBindings[agentChat.id] = ConversationAgentBinding(
            conversationId: agentChat.id, agentID: "default/reviewer", sessionID: "s1"
        )
        sut.viewModel.agentSessions["s1"] = KagentSessionSummary(
            id: "s1", agentID: "default/reviewer", name: "Agent chat", state: .creating,
            updatedAt: nil, failureMessage: nil
        )

        // When / Then
        XCTAssertEqual(sut.lifecycleBadge(for: agentChat), KagentSessionState.creating.displayName)
    }

    // MARK: - Row activity

    func test_rowActivity_ownerHoldsNoChatForTheSession_showsWhatTheListRead() {
        // Given: a session running elsewhere, which the list read and no open chat holds.
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            kagentActivity: { _, _ in nil }
        )
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        let running = KagentActiveSession(sessionID: "s1", state: .working, taskIDs: ["t1"])
        sut.viewModel.agentBindings[agentChat.id] = ConversationAgentBinding(
            conversationId: agentChat.id, agentID: "default/reviewer", sessionID: "s1"
        )
        sut.viewModel.agentActivity["default/reviewer"] = [running]

        // When / Then
        XCTAssertEqual(sut.rowActivity(agentChat)?.sessionID, "s1")
    }

    func test_rowActivity_ownerHoldsAChatForTheSession_showsItOverTheListsAnswer() {
        // Given: the list read nothing, and the owner of the open chats holds the session's chat, which
        // is waiting.
        let waiting = KagentActiveSession(sessionID: "s1", state: .inputRequired)
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            kagentActivity: { agentID, sessionID in
                agentID == "default/reviewer" && sessionID == "s1" ? waiting : nil
            }
        )
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        sut.viewModel.agentBindings[agentChat.id] = ConversationAgentBinding(
            conversationId: agentChat.id, agentID: "default/reviewer", sessionID: "s1"
        )

        // When / Then
        XCTAssertEqual(sut.rowActivity(agentChat)?.state, .inputRequired)
    }

    // MARK: - Opening

    func test_agentChatTarget_namesTheAgentAResultOpensWith() {
        // Given: the chats a search can list.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        let wholeName = Conversation(title: "Whole name", modelId: "kagent:reviewer")
        let malformed = Conversation(title: "No agent", modelId: "kagent:")
        let modelChat = Conversation(title: "Model chat", modelId: "provider/gpt-5")

        // Then: an agent chat opens with its agent, a model chat with none, and an id that names
        // no agent with none either, so neither is opened as a model chat.
        XCTAssertEqual(
            agentChat.agentChatTarget,
            KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "reviewer")
        )
        XCTAssertEqual(
            wholeName.agentChatTarget,
            KagentAgentSummary(id: "reviewer", namespace: "reviewer", name: "reviewer")
        )
        XCTAssertNil(malformed.agentChatTarget)
        XCTAssertTrue(malformed.isAgentChat)
        XCTAssertNil(modelChat.agentChatTarget)
    }

    // MARK: - Helpers

    private func makeSUT(a2aRepository: (any A2ARepository)? = nil) -> ConversationListViewModel {
        ConversationListViewModel(
            loadConversationsUseCase: loadConversations,
            deleteConversationUseCase: deleteConversation,
            pinConversationUseCase: pinConversation,
            updateConversationTagsUseCase: updateTags,
            renameConversationUseCase: renameConversation,
            fetchModelsUseCase: fetchModels,
            syncConversationsUseCase: syncConversations,
            exportBackupUseCase: exportBackup,
            importConversationsUseCase: importConversations,
            settingsManager: MockSettingsManager(),
            folderRepository: folders,
            makeKagentRepository: { self.kagentRepository },
            makeA2ARepository: { a2aRepository },
            agentConversationRepository: conversationsRepository,
            cloudRetryDelays: [.zero]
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

    /// Lets what a notification started finish before the test reads the list again.
    private func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }

    private static func a2aTask(id: String, context: String, state: A2ATaskState) -> A2ATask {
        A2ATask(
            id: id, contextID: context,
            status: A2ATaskStatus(state: state, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
    }
}

/// An A2A repository that answers one scripted `ListTasks`.
@MainActor
private final class StubA2ARepository: A2ARepository {
    let tasks: [A2ATask]

    init(tasks: [A2ATask]) {
        self.tasks = tasks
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

    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        tasks
    }

    func cancelTask(id: String) async throws -> A2ATask {
        throw StubError()
    }
}

private struct StubError: Error {}

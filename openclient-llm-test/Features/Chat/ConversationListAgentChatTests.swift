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
    private var conversationsRepository: MockConversationRepository!
    private var a2aTransport: MockA2ATransport!
    private var agentStore: StubA2AAgentStore!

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
        conversationsRepository = MockConversationRepository()
        a2aTransport = MockA2ATransport()
        agentStore = StubA2AAgentStore()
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
        conversationsRepository = nil
        a2aTransport = nil
        agentStore = nil
        try await super.tearDown()
    }

    // MARK: - Running state

    func test_reload_asksListTasksPerAgentAndGroupsByContext() async throws {
        // Given: two agents' chats in recents, and one model chat beside them.
        let agentChat = Conversation(title: "Agent chat", modelId: Conversation.agentModelID(for: "agent-coder"))
        let otherAgentChat = Conversation(
            title: "Other agent chat", modelId: Conversation.agentModelID(for: "agent-reviewer")
        )
        let modelChat = Conversation(title: "Model chat", modelId: "gpt-5")
        loadConversations.result = .success([agentChat, otherAgentChat, modelChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "agent-coder", sessionID: "s1", contextID: "ctx-1"
            ),
            ConversationAgentBinding(
                conversationId: otherAgentChat.id, agentID: "agent-reviewer", sessionID: "s2", contextID: "ctx-2"
            )
        ]
        // Each agent answers ListTasks with the tasks of its own contexts.
        a2aTransport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(Self.task(id: "task-1", contextID: "ctx-1", state: "working"))], "nextPageToken": ""}"#
        )))
        a2aTransport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(Self.task(id: "task-2", contextID: "ctx-2", state: "input-required"))], "nextPageToken": ""}"#
        )))
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.agentContextChats.count == 2 }

        // Then: each chat knows its context, and the marks come from the tasks' states.
        XCTAssertEqual(sut.agentBindings[agentChat.id]?.contextID, "ctx-1")
        XCTAssertEqual(sut.agentSession(for: agentChat)?.id, "ctx-1")
        XCTAssertEqual(sut.agentSession(for: otherAgentChat)?.id, "ctx-2")
        XCTAssertEqual(sut.agentSession(for: modelChat), nil)
        XCTAssertEqual(Set(sut.agentContextChats.keys), ["agent-coder", "agent-reviewer"])
        XCTAssertEqual(sut.agentActivity(for: agentChat)?.sessionID, "ctx-1")
        XCTAssertEqual(sut.agentActivity(for: agentChat)?.state, .working)
        XCTAssertEqual(sut.agentActivity(for: otherAgentChat)?.state, .inputRequired)
    }

    func test_reload_withoutAgentChats_clearsTheAgentState() async throws {
        // Given
        loadConversations.result = .success([Conversation(modelId: "gpt-5")])
        syncConversations.result = .synchronized
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.agentBindings.isEmpty && sut.agentContextChats.isEmpty }

        // Then: nothing was asked for a list with no agent chats.
        XCTAssertTrue(sut.agentSessions.isEmpty)
        XCTAssertTrue(sut.agentActivity.isEmpty)
    }

    func test_reload_theServerDoesNotAnswer_stillPublishesTheBindings() async throws {
        // Given: an agent chat whose binding is on the device, and a server that cannot be reached.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1", contextID: "ctx-1"
            )
        ]
        a2aTransport.respond(to: "ListTasks", with: .failure(URLError(.notConnectedToInternet)))
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.agentBindings[agentChat.id] != nil }

        // Then: the binding is published, and no context claims a state.
        XCTAssertEqual(sut.agentBindings[agentChat.id]?.contextID, "ctx-1")
        XCTAssertTrue(sut.agentContextChats.isEmpty)
        XCTAssertTrue(sut.agentActivity.isEmpty)
    }

    func test_reload_aContextTheServerNoLongerReturns_keepsTheLocalConversation() async throws {
        // Given: a binding whose context the server's ListTasks does not return. A2A has no call
        // that says a context was deleted, so the local conversation stays.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1", contextID: "gone-ctx"
            )
        ]
        a2aTransport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [], "nextPageToken": ""}"#
        )))
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { !sut.agentContextChats.isEmpty }

        // Then: the chat keeps its local place even though the server returned no context for it.
        XCTAssertEqual(sut.agentBindings[agentChat.id]?.contextID, "gone-ctx")
        XCTAssertEqual(sut.agentContextChats["kagent/coder"]?.count, 0)
        guard case .loaded(let loaded) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertTrue(loaded.conversations.contains { $0.id == agentChat.id })
    }

    func test_reload_usesListTasksWithNoContextAndNoArtifacts() async throws {
        // Given: an agent chat, so the list asks for every task of the agent.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1", contextID: "ctx-1"
            )
        ]
        a2aTransport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [], "nextPageToken": ""}"#
        )))
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { !a2aTransport.requests(for: "ListTasks").isEmpty }

        // Then: ListTasks was asked with no context and no artifacts, the agent-wide listing.
        let envelope = try XCTUnwrap(a2aTransport.requests(for: "ListTasks").first?.envelope)
        XCTAssertNil(envelope.parameter("contextId"))
        XCTAssertEqual(envelope.parameter("includeArtifacts")?.bool, false)
        XCTAssertEqual(envelope.parameter("tenant")?.string, "kagent/coder")
    }

    func test_reload_asksNoSessionServiceCall() async throws {
        // Given: an agent chat. The list reads the agent through A2A ListTasks, not the kagent
        // SessionService, so no session list or active-session call is made.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1", contextID: "ctx-1"
            )
        ]
        a2aTransport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [], "nextPageToken": ""}"#
        )))
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { !a2aTransport.requests(for: "ListTasks").isEmpty }

        // Then: the agent was read through A2A ListTasks — the one call that replaces the kagent
        // session service's session list and active-session reads.
        let listRequests = a2aTransport.requests(for: "ListTasks")
        XCTAssertFalse(listRequests.isEmpty)
        let envelope = try XCTUnwrap(listRequests.first?.envelope)
        XCTAssertEqual(envelope.parameter("tenant")?.string, "kagent/coder")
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

    func test_delete_agentChat_deletesLocallyOnly() async throws {
        // Given
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1", contextID: "ctx-1"
            )
        ]
        let sut = makeSUT()
        await appearAndSettle(sut)
        await waitUntil { sut.agentBindings[agentChat.id] != nil }

        // When
        sut.send(.deleteConversation(agentChat.id))
        await waitUntil { deleteConversation.deletedIds == [agentChat.id] && sut.agentBindings[agentChat.id] == nil }

        // Then: the chat is deleted on the device only. A2A has no delete-context call, so the
        // agent's copy stays and deleting is never conflated with stopping a run.
        XCTAssertTrue(a2aTransport.requests(for: "CancelTask").isEmpty)
        guard case .loaded(let loaded) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertTrue(loaded.conversations.isEmpty)
        XCTAssertNil(sut.agentBindings[agentChat.id])
    }

    func test_delete_agentChat_clearsTheBindingWithTheChat() async throws {
        // Given
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:kagent/coder")
        loadConversations.result = .success([agentChat])
        syncConversations.result = .synchronized
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: agentChat.id, agentID: "kagent/coder", sessionID: "s1", contextID: "ctx-1"
            )
        ]
        let sut = makeSUT()
        await appearAndSettle(sut)
        await waitUntil { sut.agentBindings[agentChat.id] != nil }

        // When
        sut.send(.deleteConversation(agentChat.id))
        await waitUntil { deleteConversation.deletedIds == [agentChat.id] && sut.agentBindings[agentChat.id] == nil }

        // Then
        XCTAssertNil(sut.agentBindings[agentChat.id])
        guard case .loaded(let loaded) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertNil(loaded.errorMessage)
    }

    // MARK: - Row content

    func test_row_namesItsTarget_andDatesIt() {
        // Given
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            a2aAgentName: { $0 == "agent-1" ? "Research Assistant" : nil }
        )
        let agentChat = Conversation(title: "Agent chat", modelId: Conversation.agentModelID(for: "agent-1"))
        let legacyAgentChat = Conversation(title: "Legacy agent chat", modelId: "kagent:default/reviewer")
        let modelChat = Conversation(title: "Model chat", modelId: "provider/gpt-5")

        // When / Then: the target by its added card or model id, then the date, on one line.
        XCTAssertTrue(sut.rowTargetLine(agentChat).hasPrefix("Research Assistant · "))
        XCTAssertTrue(sut.rowTargetLine(legacyAgentChat).hasPrefix("reviewer · "))
        XCTAssertTrue(sut.rowTargetLine(modelChat).hasPrefix("gpt-5 · "))
    }

    func test_a2aAgentRow_hasNoLifecycleBadge() {
        // Given
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {}
        )
        let agentChat = Conversation(title: "Agent chat", modelId: Conversation.agentModelID(for: "agent-1"))
        sut.viewModel.agentBindings[agentChat.id] = ConversationAgentBinding(
            conversationId: agentChat.id, agentID: "agent-1", contextID: "ctx-1"
        )
        sut.viewModel.agentSessions["ctx-1"] = KagentSessionSummary(
            id: "ctx-1", agentID: "agent-1", name: "Agent chat", state: .creating,
            updatedAt: nil, failureMessage: nil
        )

        // When / Then: A2A contexts have no session lifecycle badge.
        XCTAssertNil(sut.lifecycleBadge(for: agentChat))
    }

    func test_legacyAgentRow_carriesTheLifecycleBadgeWhileNothingRuns() {
        // Given: a session that is still creating, with nothing running in it.
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {}
        )
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        sut.viewModel.agentBindings[agentChat.id] = ConversationAgentBinding(
            conversationId: agentChat.id, agentID: "default/reviewer", sessionID: "s1", contextID: "ctx-1"
        )
        sut.viewModel.agentSessions["ctx-1"] = KagentSessionSummary(
            id: "ctx-1", agentID: "default/reviewer", name: "Agent chat", state: .creating,
            updatedAt: nil, failureMessage: nil
        )

        // When / Then
        XCTAssertEqual(sut.lifecycleBadge(for: agentChat), KagentSessionState.creating.displayName)
    }

    // MARK: - Row activity

    func test_rowActivity_ownerHoldsNoChatForTheContext_showsWhatTheListRead() {
        // Given: a context running elsewhere, which the list read and no open chat holds.
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            kagentActivity: { _, _ in nil }
        )
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        let running = KagentActiveSession(sessionID: "ctx-1", state: .working, taskIDs: ["t1"])
        sut.viewModel.agentBindings[agentChat.id] = ConversationAgentBinding(
            conversationId: agentChat.id, agentID: "default/reviewer", sessionID: "s1", contextID: "ctx-1"
        )
        sut.viewModel.agentActivity["default/reviewer"] = [running]

        // When / Then
        XCTAssertEqual(sut.rowActivity(agentChat)?.sessionID, "ctx-1")
    }

    func test_rowActivity_ownerHoldsAChatForTheContext_showsItOverTheListsAnswer() {
        // Given: the list read nothing, and the owner of the open chats holds the context's chat,
        // which is waiting.
        let waiting = KagentActiveSession(sessionID: "ctx-1", state: .inputRequired)
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            kagentActivity: { agentID, sessionID in
                agentID == "default/reviewer" && sessionID == "ctx-1" ? waiting : nil
            }
        )
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        sut.viewModel.agentBindings[agentChat.id] = ConversationAgentBinding(
            conversationId: agentChat.id, agentID: "default/reviewer", sessionID: "s1", contextID: "ctx-1"
        )

        // When / Then
        XCTAssertEqual(sut.rowActivity(agentChat)?.state, .inputRequired)
    }

    // MARK: - Opening

    func test_kagentChatTarget_namesTheAgentALegacyResultOpensWith() {
        // Given: the chats a search can list.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        let wholeName = Conversation(title: "Whole name", modelId: "kagent:reviewer")
        let malformed = Conversation(title: "No agent", modelId: "kagent:")
        let modelChat = Conversation(title: "Model chat", modelId: "provider/gpt-5")

        // Then: an agent chat opens with its agent, a model chat with none, and an id that names
        // no agent with none either, so neither is opened as a model chat.
        XCTAssertEqual(
            agentChat.kagentChatTarget,
            KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "reviewer")
        )
        XCTAssertEqual(
            wholeName.kagentChatTarget,
            KagentAgentSummary(id: "reviewer", namespace: "reviewer", name: "reviewer")
        )
        XCTAssertNil(malformed.kagentChatTarget)
        XCTAssertTrue(malformed.isAgentChat)
        XCTAssertNil(modelChat.kagentChatTarget)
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
            a2aAgentStore: agentStore,
            makeA2ARepository: { agentID in
                if let a2aRepository { return a2aRepository }
                return self.makeA2ARepository(for: agentID)
            },
            agentConversationRepository: conversationsRepository,
            cloudRetryDelays: [.zero]
        )
    }

    /// Builds the A2A repository one agent is read through, over the shared mock server, so the
    /// list exercises the real client and repository path.
    private func makeA2ARepository(for agentID: String) -> any A2ARepository {
        let host = agentID.replacingOccurrences(of: "/", with: "-")
        let url = URL(string: "https://\(host).test/a2a") ?? URL(fileURLWithPath: "/")
        let endpoint = A2AAgentEndpoint(url: url, tenant: agentID, supportsStreaming: true)
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: agentID, transport: a2aTransport)
        return A2AClientRepository(endpoint: endpoint, apiClient: client)
    }

    /// A task as ListTasks answers it, in the state named by its wire name.
    private static func task(id: String, contextID: String, state: String) -> String {
        let state = state.uppercased().replacingOccurrences(of: "-", with: "_")
        return #"{"id":"\#(id)","contextId":"\#(contextID)","status":{"state":"TASK_STATE_\#(state)"},"metadata":{}}"#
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
        let a2a = StubA2ARepository(tasks: [Self.a2aTask(id: "t1", context: "ctx-1", state: .completed)])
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
        let a2a = StubA2ARepository(tasks: [Self.a2aTask(id: "t1", context: "ctx-1", state: .completed)])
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

    /// Shows the list and waits for its first load to run to the end: the local read, the iCloud
    /// sync and the reload after it, then the model fetch. A delete sent before the reload lands
    /// races it: the mock reads the chat back and the reload puts the deleted row back in the list.
    private func appearAndSettle(_ sut: ConversationListViewModel) async {
        var modelsFetched = false
        fetchModels.onExecute = { modelsFetched = true }
        sut.send(.viewAppeared)
        await waitUntil { modelsFetched }
        fetchModels.onExecute = nil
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

    nonisolated(unsafe) private(set) var listTasksCallCount = 0

    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        listTasksCallCount += 1
        return tasks
    }

    func cancelTask(id: String) async throws -> A2ATask {
        throw StubError()
    }
}

private struct StubError: Error {}

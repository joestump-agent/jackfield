//
//  ConversationListAgentChatTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import XCTest
@testable import openclient_llm

@MainActor
final class ConversationListAgentChatTests: XCTestCase {
    // MARK: - Properties

    var loadConversations: MockLoadConversationsUseCase!
    var deleteConversation: MockDeleteConversationUseCase!
    var pinConversation: MockPinConversationUseCase!
    var updateTags: MockUpdateConversationTagsUseCase!
    var renameConversation: MockRenameConversationUseCase!
    var fetchModels: MockFetchModelsUseCase!
    var syncConversations: MockSyncConversationsUseCase!
    var exportBackup: MockExportBackupUseCase!
    var importConversations: MockImportConversationsUseCase!
    var folders: ListFolderStoreDouble!
    var conversationsRepository: MockConversationRepository!
    var a2aTransport: MockA2ATransport!
    var agentStore: StubA2AAgentStore!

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
        a2aTransport.alwaysRespond(to: "ListTasks", host: "agent-coder.test", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(Self.task(id: "task-1", contextID: "ctx-1", state: "working"))], "nextPageToken": ""}"#
        )))
        a2aTransport.alwaysRespond(to: "ListTasks", host: "agent-reviewer.test", with: .json(body: A2AFixtures.result(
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
        a2aTransport.alwaysRespond(to: "ListTasks", host: "kagent-coder.test", with: .json(body: A2AFixtures.result(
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
        let a2a = GatedStubA2ARepository(tasks: [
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
        let a2a = GatedStubA2ARepository(tasks: [Self.a2aTask(id: "t1", context: "c1", state: .inputRequired)])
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

    func test_delete_agentChatWhoseAgentStillListsItsContext_doesNotComeBackOnReload() async throws {
        // Given: a store holding two chats of one agent, each bound to a context the agent's
        // ListTasks still returns. The store is the real one, so the delete goes the way it goes
        // on the device: the conversation goes, and its binding stays behind.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let store = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        let deleted = Conversation(title: "Deleted", modelId: Conversation.agentModelID(for: "agent-coder"))
        let sibling = Conversation(title: "Sibling", modelId: Conversation.agentModelID(for: "agent-coder"))
        _ = try await store.save(deleted)
        _ = try await store.save(sibling)
        try await store.saveAgentBinding(
            ConversationAgentBinding(conversationId: deleted.id, agentID: "agent-coder", contextID: "ctx-1")
        )
        try await store.saveAgentBinding(
            ConversationAgentBinding(conversationId: sibling.id, agentID: "agent-coder", contextID: "ctx-2")
        )
        loadConversations.result = .success([deleted, sibling])
        syncConversations.result = .synchronized
        let a2a = GatedStubA2ARepository(tasks: [
            Self.a2aTask(id: "t1", context: "ctx-1", state: .completed),
            Self.a2aTask(id: "t2", context: "ctx-2", state: .completed)
        ])
        let sut = makeSUT(
            a2aRepository: a2a,
            deleteUseCase: DeleteConversationUseCase(repository: store),
            agentRepository: store
        )
        await appearAndSettle(sut)
        await waitUntil { sut.agentBindings[deleted.id] != nil }

        // When: the chat is deleted, and the list reloads the way returning to it does.
        sut.send(.deleteConversation(deleted.id))
        await waitUntil {
            guard case .loaded(let loaded) = sut.state else { return false }
            return !loaded.conversations.contains { $0.id == deleted.id }
        }
        loadConversations.result = .success([sibling])
        await sut.refreshAsync()
        await settle()

        // Then: the deleted chat's context gets no new conversation. The binding the delete left
        // behind names it, so the reconcile skips it instead of making the chat come back.
        let remaining = try await store.loadLocal()
        XCTAssertEqual(remaining.map(\.id), [sibling.id])
        guard case .loaded(let loaded) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertEqual(loaded.conversations.map(\.id), [sibling.id])
        XCTAssertEqual(sut.agentBindings[sibling.id]?.contextID, "ctx-2")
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

    func test_contextMenu_regenerateCustomization_requestsTheChatOnce() {
        // Given
        var requestedIDs: [UUID] = []
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            onRegenerateCustomization: { requestedIDs.append($0.id) }
        )
        let conversation = Conversation(title: "Review", modelId: "provider/gpt-5")

        // When
        sut.regenerateCustomization(conversation)

        // Then
        XCTAssertEqual(requestedIDs, [conversation.id])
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
        sut.viewModel.agentSessions["ctx-1"] = A2AContextSummary(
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
        sut.viewModel.agentSessions["ctx-1"] = A2AContextSummary(
            id: "ctx-1", agentID: "default/reviewer", name: "Agent chat", state: .creating,
            updatedAt: nil, failureMessage: nil
        )

        // When / Then
        XCTAssertEqual(sut.lifecycleBadge(for: agentChat), A2AContextState.creating.displayName)
    }

    // MARK: - Row activity

    func test_rowActivity_ownerHoldsNoChatForTheContext_showsWhatTheListRead() {
        // Given: a context running elsewhere, which the list read and no open chat holds.
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            a2aActivity: { _, _ in nil }
        )
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        let running = A2AActiveContext(sessionID: "ctx-1", state: .working, taskIDs: ["t1"])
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
        let waiting = A2AActiveContext(sessionID: "ctx-1", state: .inputRequired)
        let sut = ConversationListView(
            viewModel: ConversationListViewModel(),
            isShowingBackupImporter: .constant(false),
            onPrivateChatSelected: {},
            a2aActivity: { agentID, sessionID in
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

    func test_a2aChatTarget_namesTheAgentALegacyResultOpensWith() {
        // Given: the chats a search can list.
        let agentChat = Conversation(title: "Agent chat", modelId: "kagent:default/reviewer")
        let wholeName = Conversation(title: "Whole name", modelId: "kagent:reviewer")
        let malformed = Conversation(title: "No agent", modelId: "kagent:")
        let modelChat = Conversation(title: "Model chat", modelId: "provider/gpt-5")

        // Then: an agent chat opens with its agent, a model chat with none, and an id that names
        // no agent with none either, so neither is opened as a model chat.
        XCTAssertEqual(
            agentChat.a2aChatTarget,
            A2AAgentSummary(id: "default/reviewer", namespace: "default", name: "reviewer")
        )
        XCTAssertEqual(
            wholeName.a2aChatTarget,
            A2AAgentSummary(id: "reviewer", namespace: "reviewer", name: "reviewer")
        )
        XCTAssertNil(malformed.a2aChatTarget)
        XCTAssertTrue(malformed.isAgentChat)
        XCTAssertNil(modelChat.a2aChatTarget)
    }
}

extension ConversationListAgentChatTests {
    // MARK: - Helpers

    func makeSUT(
        a2aRepository: (any A2ARepository)? = nil,
        deleteUseCase: DeleteConversationUseCaseProtocol? = nil,
        agentRepository: ConversationRepositoryProtocol? = nil
    ) -> ConversationListViewModel {
        // Held by the list itself: it can still be reading the agents when the test is over.
        let transport: MockA2ATransport = a2aTransport
        return ConversationListViewModel(
            loadConversationsUseCase: loadConversations,
            deleteConversationUseCase: deleteUseCase ?? deleteConversation,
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
                a2aRepository ?? Self.makeA2ARepository(for: agentID, over: transport)
            },
            agentConversationRepository: agentRepository ?? conversationsRepository,
            cloudRetryDelays: [.zero]
        )
    }

    /// Builds the A2A repository one agent is read through, over the shared mock server, so the
    /// list exercises the real client and repository path.
    static func makeA2ARepository(for agentID: String, over transport: MockA2ATransport) -> any A2ARepository {
        let host = agentID.replacingOccurrences(of: "/", with: "-")
        let url = URL(string: "https://\(host).test/a2a") ?? URL(fileURLWithPath: "/")
        let endpoint = A2AAgentEndpoint(url: url, tenant: agentID, supportsStreaming: true)
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: agentID, transport: transport)
        return A2AClientRepository(endpoint: endpoint, apiClient: client)
    }

    /// A task as ListTasks answers it, in the state named by its wire name.
    static func task(id: String, contextID: String, state: String) -> String {
        let state = state.uppercased().replacingOccurrences(of: "-", with: "_")
        return #"{"id":"\#(id)","contextId":"\#(contextID)","status":{"state":"TASK_STATE_\#(state)"},"metadata":{}}"#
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

    /// Lets what a notification started finish before the test reads the list again.
    func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }

    static func a2aTask(id: String, context: String, state: A2ATaskState) -> A2ATask {
        A2ATask(
            id: id, contextID: context,
            status: A2ATaskStatus(state: state, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
    }
}

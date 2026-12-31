//
//  WorkCountTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/30/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Counts work instead of timing it. A test of behavior that is still wrong is a known issue that
/// names the ticket fixing it. The markers are not strict, so the fix may land first; whoever lands
/// it removes the marker, and from then on the test guards the fix.
@MainActor
final class WorkCountTests: XCTestCase {
    private var viewModels: [ChatViewModel] = []

    override func tearDown() async throws {
        for viewModel in viewModels {
            let task = viewModel.streamTask
            viewModel.send(.viewDisappeared)
            viewModel.errorDismissTask?.cancel()
            viewModel.mcpSettingsObservationTask?.cancel()
            viewModel.mcpDiscoveryTask?.cancel()
            await task?.value
            _ = await viewModel.persistenceTask?.value
        }
        viewModels = []
        try await super.tearDown()
    }

    // MARK: - Tests — Counter

    func test_record_countsOnlyWorkOfTheRecordingTaskAndItsChildren() async {
        let recorder = WorkCounter.Recorder()

        WorkCounter.record(.keychainRead)
        await WorkCounter.$recorder.withValue(recorder) {
            WorkCounter.record(.keychainRead)
            await Task { WorkCounter.record(.keychainRead) }.value
        }

        XCTAssertEqual(recorder.count(of: .keychainRead), 2)
        XCTAssertEqual(recorder.count(of: .conversationDecode), 0)
    }

    // MARK: - Tests — Fixed

    func test_streamedReply_keychainReads_doNotGrowWithItsLength() async throws {
        let short = try await keychainReads(streamingTokens: 10)
        let long = try await keychainReads(streamingTokens: 200)

        // Each turn starts with an empty cache, so a count of zero means the counter is not reached.
        XCTAssertGreaterThan(short, 0)
        XCTAssertEqual(long, short)
    }

    func test_save_decodedConversations_doNotGrowWithTheLibrary() async throws {
        let small = try await decodesPerSave(libraryCount: 10)
        let large = try await decodesPerSave(libraryCount: 40)

        // The saved chat itself is decoded, so a count of zero means the counter is not reached.
        XCTAssertGreaterThan(large, 0)
        XCTAssertEqual(large, small)
    }

    func test_loadLocal_decodesEachConversationOnce() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (repository, _) = try makeRepository(libraryCount: 10, in: directory)
        let recorder = WorkCounter.Recorder()

        let loaded = try await WorkCounter.$recorder.withValue(recorder) { try await repository.loadLocal() }

        XCTAssertGreaterThanOrEqual(loaded.count, 10)
        XCTAssertEqual(recorder.count(of: .conversationDecode), loaded.count)
    }

    func test_launch_decodesTheHistoryOnce() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (repository, _) = try makeRepository(libraryCount: 10, in: directory)
        let sync = MockSyncConversationsUseCase()
        let fetchModels = MockFetchModelsUseCase()
        fetchModels.result = .success([LLMModel(id: "test")])
        let list = makeListViewModel(
            state: .loading, load: LoadConversationsUseCase(repository: repository),
            sync: sync, fetchModels: fetchModels
        )
        let recorder = WorkCounter.Recorder()

        WorkCounter.$recorder.withValue(recorder) { list.send(.viewAppeared) }
        await fulfillment(of: [expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { !list.availableModels.isEmpty && sync.executeCallCount == 1 }
        }, evaluatedWith: nil)], timeout: 10)
        // The reload after the sync, and what else launch reads the history for.
        try await WorkCounter.$recorder.withValue(recorder) {
            await list.reloadConversations()
            _ = try await repository.loadLocal()
        }

        XCTAssertGreaterThanOrEqual(list.conversations.count, 10)
        XCTAssertEqual(recorder.count(of: .conversationDecode), list.conversations.count)
    }

    func test_historyUpdate_afterASave_decodesOneConversation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (repository, content) = try makeRepository(libraryCount: 10, in: directory)
        let list = makeListViewModel(load: LoadConversationsUseCase(repository: repository))
        await list.reloadConversations()
        var conversation = try XCTUnwrap(content.conversations().last)
        conversation.title = "Renamed"
        conversation.updatedAt = Date()
        let saved = try await repository.save(conversation)
        let recorder = WorkCounter.Recorder()

        await WorkCounter.$recorder.withValue(recorder) { await list.requestReload(of: saved.id)?.value }

        XCTAssertEqual(list.conversations.first?.title, "Renamed")
        XCTAssertGreaterThanOrEqual(list.conversations.count, 10)
        XCTAssertEqual(recorder.count(of: .conversationDecode), 1)
    }

    // MARK: - Tests — Known issues

    func test_turnWithTenToolRounds_buildsTheToolRegistryOnce() async throws {
        let sut = try makeViewModel(toolRounds: 10)
        let recorder = WorkCounter.Recorder()

        try await WorkCounter.$recorder.withValue(recorder) { try await send(sut) }

        XCTAssertGreaterThan(recorder.count(of: .toolRegistryBuild), 0)
        expectKnownIssue("#414: every round rebuilds the tool registry") {
            XCTAssertLessThanOrEqual(recorder.count(of: .toolRegistryBuild), 1)
        }
    }

    func test_turnWithTenToolRounds_reloadsTheHistoryAtMostTwice() async throws {
        // Given
        let load = MockLoadConversationsUseCase()
        let list = makeListViewModel(load: load)
        let sut = try makeViewModel(toolRounds: 10)
        await Task.yield()

        // When
        try await send(sut)

        // Then: a last update behind the turn's own marks the point where all of them are handled.
        let marker = Conversation(title: "marker", modelId: "test")
        load.result = .success([marker])
        NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
        await fulfillment(of: [expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                guard case .loaded(let state) = list.state else { return false }
                return state.conversations.first?.id == marker.id
            }
        }, evaluatedWith: nil)], timeout: 10)
        expectKnownIssue("#422: the history reads the chat again after every save, and a turn saves every round") {
            XCTAssertLessThanOrEqual(load.executeLocallyCallCount + load.executeByIDCallCount, 3)
        }
    }
}

// MARK: - Private

private extension WorkCountTests {
    func expectKnownIssue(_ reason: String, _ assertion: () -> Void) {
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        XCTExpectFailure(reason, options: options, failingBlock: assertion)
    }

    func keychainReads(streamingTokens count: Int) async throws -> Int {
        let service = "wtf.stump.jackfield.tests.\(UUID().uuidString)"
        let keychain = KeychainManager(service: service, cache: KeychainCache())
        let defaults = try XCTUnwrap(UserDefaults(suiteName: service))
        defer {
            keychain.deleteAll()
            defaults.removePersistentDomain(forName: service)
        }
        XCTAssertFalse(
            SettingsManager(defaults: defaults, keychainManager: keychain).getMCPAuthorizationScope().isEmpty
        )
        let settings = SettingsManager(
            defaults: defaults, keychainManager: KeychainManager(service: service, cache: KeychainCache())
        )
        let engine = ChatCompletionsTurnEngine(
            agentStreamUseCase: AgentStreamUseCase(
                repository: TokenStreamRepository(tokenCount: count), chunkDelay: .zero
            ),
            settingsManager: settings,
            attachmentRepository: MockAttachmentRepository(),
            mcpAuthorizationCoordinator: MCPToolAuthorizationCoordinator(settingsManager: settings),
            userQuestionCoordinator: UserQuestionCoordinator()
        )
        let recorder = WorkCounter.Recorder()
        var receivedTokens = 0
        try await WorkCounter.$recorder.withValue(recorder) {
            for try await event in engine.startTurn(makeRequest()) {
                if case .token = event { receivedTokens += 1 }
            }
        }
        XCTAssertEqual(receivedTokens, count)
        return recorder.count(of: .keychainRead)
    }

    func makeRequest() -> ChatTurnRequest {
        ChatTurnRequest(
            chatID: UUID(), assistantMessageID: UUID(),
            messages: [ChatMessage(role: .user, content: "Question")],
            model: LLMModel(id: "test", capabilities: [.functionCalling]),
            parameters: .default, systemPrompt: "", contextWindowTokens: nil,
            contextSummary: nil, contextSummaryCursorMessageID: nil, isPrivateChat: false,
            toolRegistry: ToolRegistry(tools: []), workspaceContext: "",
            applyCompaction: { _, _, _ in }
        )
    }

    func decodesPerSave(libraryCount: Int) async throws -> Int {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (repository, content) = try makeRepository(libraryCount: libraryCount, in: directory)
        // The app reads its history before it saves a chat.
        _ = try await repository.loadLocal()
        var conversation = try XCTUnwrap(content.conversations().last)
        let base = conversation
        conversation.title = "Renamed"
        conversation.updatedAt = Date()
        let changed = conversation
        let recorder = WorkCounter.Recorder()
        let saved = try await WorkCounter.$recorder.withValue(recorder) {
            try await repository.save(changed, expectedBase: base)
        }
        XCTAssertEqual(saved.title, "Renamed")
        return recorder.count(of: .conversationDecode)
    }

    func makeRepository(
        libraryCount: Int, in directory: URL
    ) throws -> (repository: ConversationRepository, content: SeededLibraryContent) {
        var content = SeededLibraryContent()
        content.chatCount = libraryCount
        content.photoCount = 0
        try content.write(to: directory)
        let storage = ConversationStorage(
            cloudSyncManager: MockCloudSyncManager(),
            attachmentRepository: AttachmentRepository(baseURL: directory), baseDirectory: directory
        )
        return (ConversationRepository(settingsManager: MockSettingsManager(), storage: storage), content)
    }

    func send(_ sut: ChatViewModel) async throws {
        sut.send(.inputChanged("Question"))
        sut.send(.sendTapped)
        await (try XCTUnwrap(sut.streamTask)).value
        _ = await sut.persistenceTask?.value
        guard case .loaded(let state) = sut.state else { return XCTFail("The chat is not loaded") }
        XCTAssertEqual(state.messages.last?.content, "Answer")
    }

    func makeViewModel(toolRounds: Int) throws -> ChatViewModel {
        let agent = MockAgentStreamUseCase()
        agent.events = (0..<toolRounds).flatMap(roundEvents) + [.token("Answer"), .completed]
        let model = LLMModel(id: "test", capabilities: [.functionCalling])
        let sut = ChatViewModel(
            draftStore: try makeTemporaryChatDraftStore(),
            state: .loaded(.init(selectedModel: model, availableModels: [model])),
            fetchModelsUseCase: MockFetchModelsUseCase(),
            attachmentRepository: MockAttachmentRepository(),
            agentStreamUseCase: agent,
            webSearchUseCase: MockWebSearchUseCase(),
            saveConversationUseCase: MockSaveConversationUseCase(),
            getChatPreferencesUseCase: MockGetChatPreferencesUseCase(),
            saveSelectedModelUseCase: MockSaveSelectedModelUseCase(),
            fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
            settingsManager: MockSettingsManager(),
            getUserProfileContextUseCase: MockGetUserProfileContextUseCase(),
            getMemoryContextUseCase: MockGetMemoryContextUseCase(),
            conversationHistoryUseCase: MockConversationHistoryUseCase(),
            memoryManager: MockMemoryManager(),
            triggerHapticFeedbackUseCase: MockTriggerHapticFeedbackUseCase(),
            streamingBackgroundUseCase: MockStreamingBackgroundUseCase(),
            notifyStreamingCompletedUseCase: MockNotifyStreamingCompletedUseCase(),
            updateConversationMetadataUseCase: MockUpdateConversationMetadataUseCase(),
            compactConversationUseCase: MockCompactConversationUseCase(),
            reminderScheduler: MockReminderScheduler()
        )
        viewModels.append(sut)
        return sut
    }

    func roundEvents(_ round: Int) -> [AgentEvent] {
        let call = ToolCall(
            id: "call-\(round)", type: "function", function: ToolCallFunction(name: "lookup", arguments: "{}")
        )
        return [
            .promptUsage(1_000 + round),
            .toolCallStarted(call),
            .toolCallCompleted(toolCallId: call.id, result: "Result", searchResults: nil),
            .transcriptAppended([
                ChatMessage(role: .assistant, content: "", toolCalls: [call]),
                ChatMessage(role: .tool, content: "Result", toolCallId: call.id, toolName: "lookup")
            ])
        ]
    }

    func makeListViewModel(
        state: ConversationListViewModel.State = .loaded(.init()),
        load: any LoadConversationsUseCaseProtocol,
        sync: MockSyncConversationsUseCase = MockSyncConversationsUseCase(),
        fetchModels: MockFetchModelsUseCase = MockFetchModelsUseCase()
    ) -> ConversationListViewModel {
        ConversationListViewModel(
            state: state,
            loadConversationsUseCase: load,
            deleteConversationUseCase: MockDeleteConversationUseCase(),
            pinConversationUseCase: MockPinConversationUseCase(),
            updateConversationTagsUseCase: MockUpdateConversationTagsUseCase(),
            renameConversationUseCase: MockRenameConversationUseCase(),
            fetchModelsUseCase: fetchModels,
            syncConversationsUseCase: sync,
            exportBackupUseCase: MockExportBackupUseCase(),
            importConversationsUseCase: MockImportConversationsUseCase(),
            settingsManager: MockSettingsManager(),
            folderRepository: ListFolderStoreDouble(),
            cloudRetryDelays: []
        )
    }
}

/// Streams a reply of one-word tokens, as a chat server does.
private struct TokenStreamRepository: ChatRepositoryProtocol {
    let tokenCount: Int

    func sendMessage(
        messages: [ChatMessage], model: String, parameters: ModelParameters
    ) async throws -> (String, TokenUsage?) {
        throw APIError.invalidResponse
    }

    func streamMessage(
        messages: [ChatMessage], model: String, parameters: ModelParameters
    ) -> AsyncThrowingStream<StreamChunk, Error> {
        AsyncThrowingStream { $0.finish(throwing: APIError.invalidResponse) }
    }

    func agentCompletion(
        messages: [ChatMessage], model: String, parameters: ModelParameters, tools: [ToolDefinition]?
    ) async throws -> ChatCompletionResponse {
        throw APIError.invalidResponse
    }

    func streamAgentCompletion(
        messages: [ChatMessage], model: String, parameters: ModelParameters, tools: [ToolDefinition]?
    ) -> AsyncThrowingStream<AgentCompletionEvent, Error> {
        let content = String(repeating: "word ", count: tokenCount)
        return AsyncThrowingStream { continuation in
            for _ in 0..<tokenCount { continuation.yield(.token("word ")) }
            continuation.yield(.completed(ChatCompletionResponse(
                id: "reply",
                choices: [.init(message: .init(
                    role: "assistant", content: content, reasoningContent: nil, images: nil, toolCalls: nil
                ), finishReason: "stop")],
                usage: nil
            )))
            continuation.finish()
        }
    }
}

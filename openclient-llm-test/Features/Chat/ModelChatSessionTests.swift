//
//  ModelChatSessionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The chat shell's adapter over `ChatViewModel`: what a model chat offers the shell, and how its
/// send and stop map onto the view model's events.
@MainActor
final class ModelChatSessionTests: XCTestCase {
    // MARK: - Properties

    private var sut: ModelChatSession!
    private var mockFetchModels: MockFetchModelsUseCase!
    private var mockPrepareImageAttachment: MockPrepareImageAttachmentUseCase!
    private var mockStreamMessage: MockStreamMessageUseCase!
    private var mockSaveConversation: MockSaveConversationUseCase!
    private var mockExportConversation: MockExportConversationUseCase!
    private var mockBranchConversation: MockBranchConversationUseCase!
    private var mockGetChatPreferences: MockGetChatPreferencesUseCase!
    private var mockGetConversationStarters: MockGetConversationStartersUseCase!
    private var mockUpdateMetadata: MockUpdateConversationMetadataUseCase!
    private var mockAttachmentRepository: MockAttachmentRepository!
    private var mockStreamingBackground: MockStreamingBackgroundUseCase!
    private var mockNotifyStreamingCompleted: MockNotifyStreamingCompletedUseCase!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        mockFetchModels = MockFetchModelsUseCase()
        mockPrepareImageAttachment = MockPrepareImageAttachmentUseCase()
        mockStreamMessage = MockStreamMessageUseCase()
        mockSaveConversation = MockSaveConversationUseCase()
        mockExportConversation = MockExportConversationUseCase()
        mockBranchConversation = MockBranchConversationUseCase()
        mockGetChatPreferences = MockGetChatPreferencesUseCase()
        mockGetConversationStarters = MockGetConversationStartersUseCase()
        mockUpdateMetadata = MockUpdateConversationMetadataUseCase()
        mockAttachmentRepository = MockAttachmentRepository()
        mockStreamingBackground = MockStreamingBackgroundUseCase()
        mockNotifyStreamingCompleted = MockNotifyStreamingCompletedUseCase()
    }

    override func tearDown() async throws {
        sut = nil
        mockFetchModels = nil
        mockPrepareImageAttachment = nil
        mockStreamMessage = nil
        mockSaveConversation = nil
        mockExportConversation = nil
        mockBranchConversation = nil
        mockGetChatPreferences = nil
        mockGetConversationStarters = nil
        mockUpdateMetadata = nil
        mockAttachmentRepository = nil
        mockStreamingBackground = nil
        mockNotifyStreamingCompleted = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// Yields until `condition` holds, or fails after a wall-clock bound.
    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not satisfied", file: file, line: line)
    }

    private func makeSession(
        conversation: Conversation? = nil,
        isPrivateChat: Bool = false,
        initialFolderID: UUID? = nil,
        state: ChatViewModel.State = .loading,
        getConversationStartersUseCase: GetConversationStartersUseCaseProtocol? = nil,
        settingsManager: SettingsManagerProtocol? = nil
    ) throws -> ModelChatSession {
        let viewModel = ChatViewModel(
            conversation: conversation,
            initialFolderID: initialFolderID,
            isPrivateChat: isPrivateChat,
            draftStore: try makeTemporaryChatDraftStore(),
            state: state,
            fetchModelsUseCase: mockFetchModels,
            prepareImageAttachmentUseCase: mockPrepareImageAttachment,
            attachmentRepository: mockAttachmentRepository,
            streamMessageUseCase: mockStreamMessage,
            saveConversationUseCase: mockSaveConversation,
            exportConversationUseCase: mockExportConversation,
            branchConversationUseCase: mockBranchConversation,
            getChatPreferencesUseCase: mockGetChatPreferences,
            settingsManager: settingsManager ?? SettingsManager(),
            getConversationStartersUseCase: getConversationStartersUseCase ?? mockGetConversationStarters,
            streamingBackgroundUseCase: mockStreamingBackground,
            notifyStreamingCompletedUseCase: mockNotifyStreamingCompleted,
            updateConversationMetadataUseCase: mockUpdateMetadata
        )
        return ModelChatSession(viewModel)
    }

    // MARK: - Tests — Capabilities

    func test_capabilities_modelChat_offersTheWholeModelSurface() throws {
        // When
        let sut = try makeSession()

        // Then
        XCTAssertEqual(
            sut.capabilities,
            ChatCapabilities(
                supportsAttachments: true,
                supportsModelSettings: true,
                supportsOnDeviceTools: true,
                supportsMessageEditing: true,
                supportsAudioRecording: true,
                showsTokenUsage: true,
                supportsPrivateChat: true
            )
        )
    }

    func test_modelViewModel_exposesTheViewModelForTheSurfacesOnlyAModelChatHas() throws {
        // Given
        let sut = try makeSession()

        // Then
        XCTAssertNotNil(sut.modelViewModel)
        XCTAssertTrue(sut.modelViewModel === sut.viewModel)
    }

    // MARK: - Tests — Target and identity

    func test_chatTarget_withSelectedModel_isTheModel() async throws {
        // Given
        let model = LLMModel(id: "gpt-4")
        mockFetchModels.result = .success([model])
        let sut = try makeSession()
        sut.viewModel.send(.viewAppeared)
        await waitUntil {
            if case .loaded = sut.viewModel.state { return true }
            return false
        }

        // When / Then
        XCTAssertEqual(sut.chatTarget, .model(model))
        XCTAssertEqual(sut.selectedModel, model)
    }

    func test_navigationTitle_withLoadedConversation_showsItsTitle() throws {
        // Given
        let conversation = Conversation(title: "Trip planning", modelId: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.conversation = conversation
        let sut = try makeSession(conversation: conversation, state: .loaded(loadedState))

        // Then
        XCTAssertEqual(sut.navigationTitle, "Trip planning")
        XCTAssertNil(sut.navigationSubtitle)
    }

    func test_isScreenLoading_whileStateIsLoading_isTrue() throws {
        // Given
        let sut = try makeSession()

        // Then
        XCTAssertTrue(sut.isScreenLoading)
    }

    // MARK: - Tests — Send and stop mapping

    func test_submit_withTextAndModel_streamsTheMessage() async throws {
        // Given
        let model = LLMModel(id: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = model
        mockStreamMessage.chunks = [.token("Hello"), .token(" there")]
        let sut = try makeSession(state: .loaded(loadedState))
        sut.setComposerText("Hi")

        // When
        sut.submit()
        await waitUntil {
            guard case .loaded(let loadedState) = sut.viewModel.state else { return false }
            return loadedState.messages.count == 2 && !loadedState.isStreaming
        }

        // Then
        guard case .loaded(let loadedState) = sut.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.messages[0].role, .user)
        XCTAssertEqual(loadedState.messages[0].content, "Hi")
        XCTAssertEqual(loadedState.messages[1].role, .assistant)
        XCTAssertEqual(loadedState.messages[1].content, "Hello there")
        XCTAssertEqual(mockStreamMessage.receivedMessages.first?.count, 1)
    }

    func test_stop_whileStreaming_endsTheResponse() async throws {
        // Given
        let model = LLMModel(id: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = model
        mockStreamMessage.chunks = [.token("One"), .token("Two"), .token("Three")]
        mockStreamMessage.tokenDelay = .milliseconds(60)
        let sut = try makeSession(state: .loaded(loadedState))
        sut.setComposerText("Hi")
        sut.submit()
        await waitUntil { sut.isStreaming }

        // When
        sut.stop()
        await waitUntil { !sut.isStreaming }

        // Then
        XCTAssertFalse(sut.isStreaming)
    }

    func test_composerText_setText_reflectsInTheComposer() throws {
        // Given
        let model = LLMModel(id: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = model
        let sut = try makeSession(state: .loaded(loadedState))

        // When
        sut.setComposerText("Draft")

        // Then
        XCTAssertEqual(sut.composerText, "Draft")
        XCTAssertTrue(sut.canSend)
    }

    func test_canSend_withoutAModel_isFalse() throws {
        // Given
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))
        sut.setComposerText("Hi")

        // Then
        XCTAssertFalse(sut.canSend)
    }

    // MARK: - Tests — Transcript

    func test_transcriptValue_withNoMessages_leavesTheChatEmpty() throws {
        // Given
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))

        // Then
        XCTAssertTrue(sut.isEmptyChat)
        XCTAssertTrue(sut.transcriptValue.messages.isEmpty)
    }

    func test_refreshFrozenTranscript_carriesTheSpeechPlaybackOver() throws {
        // Given
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))
        let frozen = sut.transcriptValue
        var live = frozen
        live.speechPlayback = .playing(UUID())

        // When
        let refreshed = sut.refreshFrozenTranscript(frozen: frozen, live: live)

        // Then
        XCTAssertEqual(refreshed.speechPlayback, live.speechPlayback)
    }

    // MARK: - Tests — Options menu

    func test_optionsMenuActions_withConversationAndMessages_offersTheModelMenu() async throws {
        // Given
        let conversation = Conversation(modelId: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.conversation = conversation
        loadedState.selectedModel = LLMModel(id: "gpt-4")
        loadedState.messages = [ChatMessage(role: .user, content: "Hi")]
        let sut = try makeSession(conversation: conversation, state: .loaded(loadedState))

        // When
        let actions = sut.optionsMenuActions()

        // Then: sorted by title, with no media row while no message carries an attachment.
        let expected: [ChatView.MenuAction] = [.export, .favourites, .modelParameters, .regenerateCustomization, .systemPrompt]
        XCTAssertEqual(actions.map(\.id), expected.map(\.id))
        XCTAssertTrue(sut.showsOptionsMenuTip)
    }

    func test_optionsMenuActions_withoutMessages_offersTheBasicsOnly() throws {
        // Given
        let conversation = Conversation(modelId: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.conversation = conversation
        let sut = try makeSession(conversation: conversation, state: .loaded(loadedState))

        // When
        let actions = sut.optionsMenuActions()

        // Then
        XCTAssertEqual(
            actions.map(\.id),
            [ChatView.MenuAction.modelParameters, .regenerateCustomization, .systemPrompt].map(\.id)
        )
    }

    func test_regenerateCustomization_runsBothGenerationsOnceAndUpdatesOpenChat() async throws {
        // Given
        let conversation = Conversation(title: "Old title", modelId: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.conversation = conversation
        loadedState.conversationStarters = [ConversationStarter(icon: "book", text: "Old starter")]
        let updated = Conversation(id: conversation.id, title: "Generated title", modelId: "gpt-4")
        mockUpdateMetadata.result = updated
        let replacements = [ConversationStarter(icon: "lightbulb", text: "New starter")]
        mockGetConversationStarters.regenerateResult = replacements
        let sut = try makeSession(conversation: conversation, state: .loaded(loadedState))

        // When
        sut.regenerateCustomization()
        await waitUntil {
            !sut.viewModel.isRegeneratingCustomization
                && mockUpdateMetadata.executeCallCount == 1
                && mockGetConversationStarters.regenerateCallCount == 1
        }

        // Then
        XCTAssertEqual(mockUpdateMetadata.executeCallCount, 1)
        XCTAssertEqual(mockGetConversationStarters.regenerateCallCount, 1)
        guard case .loaded(let state) = sut.viewModel.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertEqual(state.conversation?.title, "Generated title")
        XCTAssertEqual(state.conversationStarters.map(\.text), ["New starter"])
        XCTAssertFalse(sut.isRegeneratingCustomization)
    }

    func test_optionsMenuActions_whileStreaming_isEmpty() throws {
        // Given
        let conversation = Conversation(modelId: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.conversation = conversation
        loadedState.isStreaming = true
        let sut = try makeSession(conversation: conversation, state: .loaded(loadedState))

        // When / Then
        XCTAssertTrue(sut.optionsMenuActions().isEmpty)
        XCTAssertNil(sut.menuExportedData)
    }

    // MARK: - Tests — Picker

    func test_isPickerDisabled_whileStreaming_isTrue() throws {
        // Given
        var loadedState = ChatViewModel.LoadedState()
        loadedState.isStreaming = true
        let sut = try makeSession(state: .loaded(loadedState))

        // Then
        XCTAssertTrue(sut.isPickerDisabled)
    }

    func test_availableModels_reflectTheLoadedCatalog() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "gpt-4"), LLMModel(id: "llama3")])
        let sut = try makeSession()
        sut.viewModel.send(.viewAppeared)
        await waitUntil { !sut.availableModels.isEmpty }

        // Then
        XCTAssertEqual(sut.availableModels.map(\.id), ["gpt-4", "llama3"])
    }

    // MARK: - Tests — Questions

    func test_presentedQuestion_withNoPendingQuestion_isNil() throws {
        // Given
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))

        // Then
        XCTAssertNil(sut.presentedQuestion)
        XCTAssertEqual(sut.presentedQuestionTitle, String(localized: "Question"))
    }

    // MARK: - Tests — Private chat

    func test_isPrivateChat_withPrivateSession_isTrue() throws {
        // Given
        let sut = try makeSession(isPrivateChat: true, state: .loaded(ChatViewModel.LoadedState()))

        // Then
        XCTAssertTrue(sut.isPrivateChat)
        XCTAssertTrue(sut.canTogglePrivateChat)
    }

    func test_togglePrivateChat_beforeTheFirstMessage_flipsTheState() throws {
        // Given
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))
        XCTAssertFalse(sut.isPrivateChat)

        // When
        sut.togglePrivateChat()

        // Then
        XCTAssertTrue(sut.isPrivateChat)
        XCTAssertTrue(sut.canTogglePrivateChat)
    }

    // MARK: - Tests — Screen plumbing

    func test_screenAppeared_sendsViewAppearedAndLoads() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "gpt-4")])
        let sut = try makeSession()

        // When
        sut.screenAppeared()
        await waitUntil {
            if case .loaded = sut.viewModel.state { return true }
            return false
        }

        // Then
        guard case .loaded(let loadedState) = sut.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.availableModels.count, 1)
    }
}

// MARK: - Regenerate Customization

extension ModelChatSessionTests {
    func test_regenerateCustomization_whenBothGenerationsFail_keepsExistingValues() async throws {
        // Given
        let conversation = Conversation(title: "Old title", modelId: "gpt-4")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.conversation = conversation
        loadedState.conversationStarters = [ConversationStarter(icon: "book", text: "Old starter")]
        mockUpdateMetadata.error = URLError(.notConnectedToInternet)
        mockGetConversationStarters.regenerateError = URLError(.notConnectedToInternet)
        let sut = try makeSession(conversation: conversation, state: .loaded(loadedState))

        // When
        sut.regenerateCustomization()
        await waitUntil {
            !sut.viewModel.isRegeneratingCustomization
                && mockUpdateMetadata.executeCallCount == 1
                && mockGetConversationStarters.regenerateCallCount == 1
        }

        // Then
        guard case .loaded(let state) = sut.viewModel.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertEqual(state.conversation?.title, "Old title")
        XCTAssertEqual(state.conversationStarters.map(\.text), ["Old starter"])
        XCTAssertFalse(sut.isRegeneratingCustomization)
    }
}

extension ModelChatSessionTests {
    func test_regenerateStarters_afterLoadingEmptyChat_generatesPool() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "gpt-4")])
        let replacements = [ConversationStarter(icon: "lightbulb", text: "New starter")]
        mockGetConversationStarters.regeneratedStarters = replacements

        // When
        let sut = try makeSession()
        sut.screenAppeared()

        // Then
        await waitUntil {
            guard mockGetConversationStarters.regenerateIfNeededCallCount == 1 else { return false }
            guard case .loaded(let state) = sut.viewModel.state else { return false }
            return state.conversationStarters.map(\.text) == ["New starter"]
        }
        XCTAssertEqual(mockGetConversationStarters.regenerateIfNeededCallCount, 1)
        XCTAssertEqual(mockGetConversationStarters.lastRegenerationContext, .model)
    }

    func test_reevaluateStarters_withFreshPool_makesNoCall() throws {
        // Given
        mockGetConversationStarters.staleOrMissing = false
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))

        // When
        sut.reevaluateStarters()

        // Then
        XCTAssertEqual(mockGetConversationStarters.regenerateIfNeededCallCount, 0)
        XCTAssertEqual(mockGetConversationStarters.regenerateCallCount, 0)
    }

    func test_reevaluateStarters_duringGeneration_coalescesTriggers() async throws {
        // Given
        let gate = TestAsyncGate()
        mockGetConversationStarters.regenerationGate = gate
        mockGetConversationStarters.regeneratedStarters = [
            ConversationStarter(icon: "lightbulb", text: "New starter")
        ]
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))

        // When
        sut.reevaluateStarters()
        await waitUntil { mockGetConversationStarters.regenerateIfNeededCallCount == 1 }
        sut.reevaluateStarters()
        await Task.yield()

        // Then
        XCTAssertEqual(mockGetConversationStarters.regenerateIfNeededCallCount, 1)
        await gate.open()
        await waitUntil {
            guard case .loaded(let state) = sut.viewModel.state else { return false }
            return state.conversationStarters.map(\.text) == ["New starter"]
        }
        XCTAssertEqual(mockGetConversationStarters.regenerateIfNeededCallCount, 1)
    }

    func test_targetSwitch_reevaluatesStarters() async throws {
        // Given
        let first = LLMModel(id: "first")
        let second = LLMModel(id: "second")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = first
        loadedState.availableModels = [first, second]
        mockGetConversationStarters.regeneratedStarters = [
            ConversationStarter(icon: "lightbulb", text: "New starter")
        ]
        let sut = try makeSession(state: .loaded(loadedState))

        // When
        _ = ChatTargetSwitch.selectModel(from: .model(sut), second)

        // Then
        await waitUntil { mockGetConversationStarters.regenerateIfNeededCallCount == 1 }
        XCTAssertEqual(mockGetConversationStarters.lastRegenerationContext, .model)
    }

    func test_customizationModelChange_reevaluatesStarters() async throws {
        // Given
        let settings = MockSettingsManager()
        settings.selectedCustomizationModelId = "old-model"
        mockGetConversationStarters.regeneratedStarters = [
            ConversationStarter(icon: "lightbulb", text: "New starter")
        ]
        let sut = try makeSession(
            state: .loaded(ChatViewModel.LoadedState()),
            settingsManager: settings
        )
        await Task.yield()

        // When
        settings.setSelectedCustomizationModelId("new-model")
        NotificationCenter.default.post(name: .customizationModelDidChange, object: nil)

        // Then
        await waitUntil { mockGetConversationStarters.regenerateIfNeededCallCount == 1 }
        XCTAssertEqual(mockGetConversationStarters.lastRegenerationContext, .model)
    }
}

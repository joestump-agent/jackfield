//
//  ChatViewModelTurnEngineTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// MARK: - Tests — Chat turn engine seam

/// Drives the chat view model with a scripted `ChatTurnEngine`, covering the seam between the
/// view model and the engine that runs a turn.
@MainActor
final class ChatViewModelTurnEngineTests: XCTestCase {
    // MARK: - Properties

    private var mockFetchModels: MockFetchModelsUseCase!
    private var mockSaveConversation: MockSaveConversationUseCase!
    private var mockStreamingBackground: MockStreamingBackgroundUseCase!
    private var mockNotifyStreamingCompleted: MockNotifyStreamingCompletedUseCase!
    private var engine: MockChatTurnEngine!
    private var viewModels: [ChatViewModel] = []

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        mockFetchModels = MockFetchModelsUseCase()
        mockSaveConversation = MockSaveConversationUseCase()
        mockStreamingBackground = MockStreamingBackgroundUseCase()
        mockNotifyStreamingCompleted = MockNotifyStreamingCompletedUseCase()
        engine = MockChatTurnEngine()
        mockFetchModels.result = .success([LLMModel(id: "chat-model", capabilities: [])])
    }

    override func tearDown() async throws {
        for viewModel in viewModels {
            viewModel.errorDismissTask?.cancel()
            viewModel.mcpSettingsObservationTask?.cancel()
            viewModel.mcpDiscoveryTask?.cancel()
            viewModel.builtInToolSettingsObservationTask?.cancel()
            viewModel.modelConfigurationObservationTask?.cancel()
        }
        viewModels = []
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_send_scriptedEngine_foldsTokenEventsIntoAssistantMessage() async throws {
        // Given
        engine.events = [.token("Hello"), .token(" world")]
        let sut = try await makeViewModel()

        // When
        await sendAndEndStream(sut)

        // Then
        let loadedState = try requireLoadedState(of: sut)
        XCTAssertEqual(loadedState.messages.last?.content, "Hello world")
        XCTAssertFalse(loadedState.isStreaming)
        XCTAssertNil(loadedState.errorMessage)
        XCTAssertEqual(mockSaveConversation.executeCallCount, 1)
        XCTAssertEqual(mockStreamingBackground.completionResults, [true])
    }

    /// The chat the app builds injects neither use case, so the defaults must reach the engine:
    /// without them a model chat silently stops sending the user's profile and memories.
    func test_init_defaultEngine_isGivenTheProfileAndMemoryContexts() throws {
        for (isPrivateChat, expected) in [(false, true), (true, false)] {
            let sut = ChatViewModel(isPrivateChat: isPrivateChat, settingsManager: MockSettingsManager())
            viewModels.append(sut)
            let engine = try XCTUnwrap(sut.turnEngine as? ChatCompletionsTurnEngine)
            for name in ["getUserProfileContextUseCase", "getMemoryContextUseCase"] {
                let held = try XCTUnwrap(Mirror(reflecting: engine).children.first { $0.label == name }).value
                XCTAssertEqual(!Mirror(reflecting: held).children.isEmpty, expected, "\(name) private=\(isPrivateChat)")
            }
        }
    }

    func test_send_scriptedEngine_requestCarriesTurnInputs() async throws {
        // Given
        engine.events = []
        let sut = try await makeViewModel(isPrivateChat: true)

        // When
        sut.send(.inputChanged("Hi"))
        sut.send(.sendTapped)
        await waitUntil { !self.engine.requests.isEmpty }

        // Then
        let request = try XCTUnwrap(engine.requests.last)
        let loadedState = try requireLoadedState(of: sut)
        XCTAssertEqual(request.model.id, "chat-model")
        XCTAssertEqual(request.messages.count, 1)
        XCTAssertEqual(request.messages.last?.role, .user)
        XCTAssertEqual(request.messages.last?.content, "Hi")
        XCTAssertNotEqual(request.assistantMessageID, request.messages.last?.id)
        XCTAssertEqual(loadedState.messages.last?.id, request.assistantMessageID)
        XCTAssertEqual(request.chatID, loadedState.pendingSessionId)
        XCTAssertEqual(request.isPrivateChat, true)
        XCTAssertTrue(request.toolRegistry.definitions.isEmpty, "Regular chat streaming receives no tools")
        XCTAssertEqual(request.parameters, .default)
        XCTAssertEqual(request.contextWindowTokens, nil)
        XCTAssertNil(request.contextSummary)
        XCTAssertNil(request.contextSummaryCursorMessageID)
        XCTAssertEqual(request.systemPrompt, "")
    }

    func test_send_agentModel_requestCarriesBuiltInToolRegistry() async throws {
        // Given
        engine.events = [.token("Answer")]
        let sut = try await makeViewModel(model: LLMModel(id: "agent-model", capabilities: [.functionCalling]))

        // When
        sut.send(.inputChanged("Hi"))
        sut.send(.sendTapped)
        await waitUntil {
            guard case .loaded(let loadedState) = sut.state else { return false }
            return loadedState.messages.last?.content == "Answer"
        }

        // Then
        let request = try XCTUnwrap(engine.requests.last)
        let names = Set(request.toolRegistry.definitions.map(\.function.name))
        XCTAssertTrue(names.isSuperset(of: ["ask_user", "get_current_datetime", "todos", "get_reminders"]))
        XCTAssertTrue(
            names.isSubset(of: Set(BuiltInTool.allCases.map(\.rawValue))),
            "Only built-in tools are advertised"
        )
    }

    func test_stop_streamingTapped_stopsTheTurnUnderWay() async throws {
        // Given
        engine.holdsStreamOpen = true
        let sut = try await makeViewModel()

        // When
        sut.send(.inputChanged("Hi"))
        sut.send(.sendTapped)
        await waitUntil { !self.engine.requests.isEmpty }
        XCTAssertTrue(try requireLoadedState(of: sut).isStreaming)
        let stopCountBeforeTapping = engine.stopCallCount
        sut.send(.stopStreamingTapped)

        // Then
        XCTAssertEqual(engine.stopCallCount, stopCountBeforeTapping + 1)
        let loadedState = try requireLoadedState(of: sut)
        XCTAssertFalse(loadedState.isStreaming)
        XCTAssertNil(sut.activeAssistantMessageId)
    }

    func test_userQuestionSubmitted_forwardsAnswerToEngine() async throws {
        // Given
        engine.holdsStreamOpen = true
        let sut = try await makeViewModel()
        sut.send(.inputChanged("Hi"))
        sut.send(.sendTapped)
        await waitUntil { !self.engine.requests.isEmpty }

        // When
        let questionId = UUID()
        sut.send(.userQuestionSubmitted(questionId: questionId, text: "  Paris  "))

        // Then
        XCTAssertEqual(engine.answeredQuestions.count, 1)
        XCTAssertEqual(engine.answeredQuestions.first?.questionID, questionId)
        XCTAssertEqual(engine.answeredQuestions.first?.text, "  Paris  ")
    }

    func test_engineFailure_removesEmptyAssistantMessageAndReportsError() async throws {
        // Given
        engine.error = URLError(.notConnectedToInternet)
        let sut = try await makeViewModel()

        // When
        await sendAndEndStream(sut)

        // Then
        let loadedState = try requireLoadedState(of: sut)
        XCTAssertEqual(loadedState.messages.last?.role, .user, "The empty assistant placeholder is removed")
        XCTAssertEqual(loadedState.errorMessage, URLError(.notConnectedToInternet).localizedDescription)
        XCTAssertFalse(loadedState.isStreaming)
        XCTAssertEqual(mockStreamingBackground.completionResults, [false])
        XCTAssertEqual(mockNotifyStreamingCompleted.completionCallCount, 0)
    }

    // MARK: - Private

    private func makeViewModel(
        isPrivateChat: Bool = false,
        model: LLMModel? = nil
    ) async throws -> ChatViewModel {
        let selectedModel = model ?? LLMModel(id: "chat-model", capabilities: [])
        mockFetchModels.result = .success([selectedModel])
        let viewModel = ChatViewModel(
            isPrivateChat: isPrivateChat,
            draftStore: try makeTemporaryChatDraftStore(),
            fetchModelsUseCase: mockFetchModels,
            prepareImageAttachmentUseCase: MockPrepareImageAttachmentUseCase(),
            attachmentRepository: MockAttachmentRepository(),
            saveConversationUseCase: mockSaveConversation,
            exportConversationUseCase: MockExportConversationUseCase(),
            branchConversationUseCase: MockBranchConversationUseCase(),
            getChatPreferencesUseCase: MockGetChatPreferencesUseCase(),
            saveSelectedModelUseCase: MockSaveSelectedModelUseCase(),
            setWebSearchEnabledUseCase: MockSetWebSearchEnabledUseCase(),
            fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
            settingsManager: MockSettingsManager(),
            resolveAudioModelIdsUseCase: MockResolveAudioModelIdsUseCase(),
            getUserProfileContextUseCase: MockGetUserProfileContextUseCase(),
            getMemoryContextUseCase: MockGetMemoryContextUseCase(),
            getConversationStartersUseCase: MockGetConversationStartersUseCase(),
            playAudioUseCase: MockPlayAudioUseCase(),
            recordAudioUseCase: MockRecordAudioUseCase(),
            triggerHapticFeedbackUseCase: MockTriggerHapticFeedbackUseCase(),
            streamingBackgroundUseCase: mockStreamingBackground,
            notifyStreamingCompletedUseCase: mockNotifyStreamingCompleted,
            compactConversationUseCase: MockCompactConversationUseCase(),
            reminderScheduler: MockReminderScheduler(),
            turnEngine: engine
        )
        viewModels.append(viewModel)
        viewModel.send(.viewAppeared)
        await waitUntil {
            if case .loaded = viewModel.state { return true }
            return false
        }
        return viewModel
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not satisfied")
    }

    private func requireLoadedState(of viewModel: ChatViewModel) throws -> ChatViewModel.LoadedState {
        try XCTUnwrap({
            if case .loaded(let loadedState) = viewModel.state { return loadedState }
            return nil
        }(), "Expected loaded state")
    }

    /// Sends the composer text and waits until the turn released its streaming background task,
    /// which happens only after the final assistant message is published.
    private func sendAndEndStream(_ viewModel: ChatViewModel, text: String = "Hi") async {
        let ended = expectation(description: "Stream released its background task")
        mockStreamingBackground.onEnd = { _ in ended.fulfill() }
        viewModel.send(.inputChanged(text))
        viewModel.send(.sendTapped)
        await waitUntil { !self.engine.requests.isEmpty }
        await fulfillment(of: [ended], timeout: 10)
        mockStreamingBackground.onEnd = nil
    }
}

//
//  ChatViewModelAgentStreamingTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 01/10/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatViewModelAgentStreamingTests: XCTestCase {
    private let agent = MockAgentStreamUseCase()
    private let background = MockStreamingBackgroundUseCase()
    private let save = MockSaveConversationUseCase()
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

    func test_send_discardedRound_doesNotLeakBufferedProgressIntoFinalResponse() async throws {
        // Given
        agent.events = [
            .token("Intermediate"), .token(" text"), .reasoning("Intermediate reasoning"),
            .responseDiscarded,
            .reasoning("Final reasoning"), .token("Final"), .token(" answer"), .completed
        ]
        let sut = makeViewModel()

        // When
        let state = try await send(sut)

        // Then
        XCTAssertEqual(state.messages.last?.content, "Final answer")
        XCTAssertEqual(state.messages.last?.reasoningContent, "Final reasoning")
        XCTAssertFalse(state.isStreaming)
        XCTAssertNil(state.errorMessage)
        XCTAssertTrue(sut.streamingUpdateBuffer.updates.isEmpty)
        XCTAssertNil(sut.streamingUpdateBuffer.flushTask)
        XCTAssertEqual(background.completionResults, [true])
    }

    func test_send_errorWithBufferedProgress_preservesPartialContentAndReasoning() async throws {
        // Given
        agent.events = [.token("Partial"), .token(" tail"), .reasoning("Reasoning")]
        agent.error = APIError.serverUnreachable
        let sut = makeViewModel()

        // When
        let state = try await send(sut)

        // Then
        XCTAssertEqual(state.messages.last?.content, "Partial tail")
        XCTAssertEqual(state.messages.last?.reasoningContent, "Reasoning")
        XCTAssertFalse(state.isStreaming)
        XCTAssertNotNil(state.errorMessage)
        XCTAssertNil(sut.streamingUpdateBuffer.flushTask)
        XCTAssertEqual(background.completionResults, [false])
    }

    func test_send_discardedProgress_preservesDeliveredImagesAndUsage() async throws {
        // Given
        let data = try XCTUnwrap(Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"))
        agent.events = [
            .generatedImage(GeneratedImage(data: data, mimeType: "image/gif", revisedPrompt: nil)),
            .usage(TokenUsage(promptTokens: 10, completionTokens: 5, totalTokens: 15)),
            .token("Intermediate"), .token(" text"), .responseDiscarded,
            .token("Answer"), .completed
        ]
        let sut = makeViewModel()

        // When
        let state = try await send(sut)

        // Then
        XCTAssertEqual(state.messages.last?.content, "Answer")
        XCTAssertEqual(state.messages.last?.attachments.first?.transientData, data)
        XCTAssertEqual(state.messages.last?.attachments.count, 1)
        XCTAssertEqual(state.messages.last?.tokenUsage?.totalTokens, 15)
        XCTAssertNil(state.errorMessage)
    }

    func test_send_tokenBurst_groupsUpdatesAndFlushesCompleteAnswer() async throws {
        // Given
        agent.events = (0..<1_000).map { _ in .token("a") } + [.completed]
        let sut = makeViewModel()

        // When
        let state = try await send(sut)

        // Then
        XCTAssertEqual(state.messages.last?.content, String(repeating: "a", count: 1_000))
        XCTAssertLessThan(state.streamingRevision, 1_000)
        XCTAssertNil(sut.activeAssistantMessageId)
        XCTAssertNil(state.errorMessage)
    }

    func test_send_invalidToolRound_doesNotPersistOrRestoreProvisionalResponse() async throws {
        // Given
        let api = MockAPIClient()
        api.streamChunks = try [
            AgentStreamingFixture.chunk(content: "Provisional answer", reasoning: "Provisional reasoning"),
            AgentStreamingFixture.chunk(calls: [
                AgentStreamingFixture.call(id: "call", name: "get_current_datetime", arguments: "{")
            ], finish: "length")
        ]
        let useCase = AgentStreamUseCase(
            repository: ChatRepository(apiClient: api, attachmentRepository: MockAttachmentRepository()),
            chunkDelay: .zero
        )
        let sut = makeViewModel(isPrivateChat: false, agentStreamUseCase: useCase)

        // When
        let state = try await send(sut)
        let saved = try XCTUnwrap(save.savedConversations.last)
        let restoredConversation = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(saved))
        let restored = makeViewModel(isPrivateChat: false)
        restored.send(.conversationLoaded(restoredConversation))

        // Then
        XCTAssertNotNil(state.errorMessage)
        XCTAssertFalse(state.isStreaming)
        XCTAssertEqual(saved.messages.map(\.role), [.user])
        XCTAssertEqual(saved.messages, state.messages)
        guard case .loaded(let restoredState) = restored.state else { return XCTFail("Expected restored conversation") }
        XCTAssertEqual(restoredState.messages, saved.messages)
        XCTAssertTrue(sut.streamingUpdateBuffer.updates.isEmpty)
        XCTAssertNil(sut.streamingUpdateBuffer.flushTask)
        XCTAssertEqual(api.streamRequestCount, 1)
    }

    func test_applyAgentEvent_toolCallLifecycle_showsLiveRoundUntilTranscriptLands() {
        // Given
        let sut = makeViewModel()
        let user = ChatMessage(role: .user, content: "Question")
        let assistant = ChatMessage(role: .assistant, content: "")
        let call = ToolCall(
            id: "call-1", type: "function", function: ToolCallFunction(name: "get_current_datetime", arguments: "{}")
        )
        var state = ChatViewModel.LoadedState(messages: [user, assistant], isStreaming: true)

        // When
        sut.applyAgentEvent(.toolCallStarted(call), to: &state, assistantMessageId: assistant.id)
        let running = ChatMessageListState(loadedState: state)
        sut.applyAgentEvent(
            .usage(TokenUsage(promptTokens: 120, completionTokens: 20, totalTokens: 140)),
            to: &state, assistantMessageId: assistant.id
        )
        sut.applyAgentEvent(
            .toolCallCompleted(toolCallId: "call-1", result: "10:00", searchResults: nil),
            to: &state, assistantMessageId: assistant.id
        )
        let completed = ChatMessageListState(loadedState: state)
        let transcript = [
            ChatMessage(role: .assistant, content: "", toolCalls: [call]),
            ChatMessage(role: .tool, content: "10:00", toolCallId: "call-1", toolName: "get_current_datetime")
        ]
        sut.applyAgentEvent(.transcriptAppended(transcript), to: &state, assistantMessageId: assistant.id)
        let settled = ChatMessageListState(loadedState: state)

        // Then
        XCTAssertEqual(running.liveAgentRound?.toolCalls.map(\.outcome), [.running])
        XCTAssertEqual(completed.liveAgentRound?.toolCalls.map(\.outcome), [.completed])
        XCTAssertEqual(completed.liveAgentRound?.usage?.totalTokens, 140)
        XCTAssertNil(settled.liveAgentRound)
        XCTAssertTrue(state.liveAgentToolCalls.isEmpty)
        XCTAssertEqual(settled.agentRounds[transcript[0].id]?.toolCalls.map(\.result), ["10:00"])
        XCTAssertEqual(settled.agentRounds[transcript[0].id]?.roundIndex, 1)
        XCTAssertEqual(
            state.agentRoundUsages,
            [transcript[0].id: TokenUsage(promptTokens: 120, completionTokens: 20, totalTokens: 140)]
        )
        XCTAssertEqual(settled.messages.map(\.id), [user.id, transcript[0].id, assistant.id])
    }

    func test_applyAgentEvent_usageAcrossRounds_recordsOnlyEachRoundDelta() {
        // Given
        let sut = makeViewModel()
        let assistant = ChatMessage(role: .assistant, content: "")
        var state = ChatViewModel.LoadedState(messages: [assistant], isStreaming: true)
        let transcript = [ChatMessage(role: .assistant, content: "", toolCalls: [
            ToolCall(id: "call-1", type: "function", function: ToolCallFunction(name: "web_search", arguments: "{}"))
        ])]

        // When
        sut.applyAgentEvent(
            .usage(TokenUsage(promptTokens: 100, completionTokens: 10, totalTokens: 110, generationSeconds: 2)),
            to: &state, assistantMessageId: assistant.id
        )
        let firstDelta = state.pendingAgentRoundUsage
        sut.applyAgentEvent(.transcriptAppended(transcript), to: &state, assistantMessageId: assistant.id)
        sut.applyAgentEvent(
            .usage(TokenUsage(promptTokens: 230, completionTokens: 35, totalTokens: 265, generationSeconds: 5)),
            to: &state, assistantMessageId: assistant.id
        )

        // Then
        XCTAssertEqual(
            firstDelta,
            TokenUsage(promptTokens: 100, completionTokens: 10, totalTokens: 110, generationSeconds: 2)
        )
        XCTAssertEqual(
            state.agentRoundUsages,
            [transcript[0].id: TokenUsage(
                promptTokens: 100, completionTokens: 10, totalTokens: 110, generationSeconds: 2
            )]
        )
        XCTAssertEqual(
            state.pendingAgentRoundUsage,
            TokenUsage(promptTokens: 130, completionTokens: 25, totalTokens: 155, generationSeconds: 3)
        )
        XCTAssertEqual(state.messages[1].tokenUsage?.totalTokens, 265)
    }

    func test_applyAgentEvent_activityRowsChange_followsBottomOnlyWhileAttached() {
        // Given
        let sut = makeViewModel()
        let assistant = ChatMessage(role: .assistant, content: "")
        let call = ToolCall(
            id: "call-1", type: "function", function: ToolCallFunction(name: "web_search", arguments: "{}")
        )
        var state = ChatViewModel.LoadedState(messages: [assistant], isStreaming: true)
        let initial = ChatScrollState.Snapshot(loadedState: state)
        var attached = ChatScrollState()
        var detached = ChatScrollState()
        detached.userScrollBegan()

        // When
        sut.applyAgentEvent(.toolCallStarted(call), to: &state, assistantMessageId: assistant.id)
        let started = ChatScrollState.Snapshot(loadedState: state)
        sut.applyAgentEvent(
            .transcriptAppended([ChatMessage(role: .assistant, content: "", toolCalls: [call])]),
            to: &state, assistantMessageId: assistant.id
        )
        let settled = ChatScrollState.Snapshot(loadedState: state)

        // Then
        XCTAssertTrue(attached.update(from: initial, to: started))
        XCTAssertTrue(attached.update(from: started, to: settled))
        XCTAssertFalse(detached.update(from: initial, to: started))
        XCTAssertFalse(detached.update(from: started, to: settled))
    }

    func test_send_afterFinalRoundReportedUsage_doesNotAttributeItToNextTurn() async throws {
        // Given
        agent.events = [
            .usage(TokenUsage(promptTokens: 100, completionTokens: 10, totalTokens: 110)), .token("Answer"), .completed
        ]
        let sut = makeViewModel()
        _ = try await send(sut)
        let round = ChatMessage(role: .assistant, content: "", toolCalls: [
            ToolCall(id: "call-1", type: "function", function: ToolCallFunction(name: "web_search", arguments: "{}"))
        ])
        agent.events = [.transcriptAppended([round]), .token("Second answer"), .completed]

        // When
        let state = try await send(sut)

        // Then
        XCTAssertTrue(state.messages.contains { $0.id == round.id })
        XCTAssertTrue(state.agentRoundUsages.isEmpty)
    }

    func test_send_toolFailureDuringToolCall_clearsLiveToolCalls() async throws {
        // Given
        agent.events = [.toolCallStarted(ToolCall(
            id: "call", type: "function", function: ToolCallFunction(name: "get_current_datetime", arguments: "{}")
        ))]
        agent.error = APIError.serverUnreachable
        let sut = makeViewModel()

        // When
        let state = try await send(sut)

        // Then
        XCTAssertTrue(state.liveAgentToolCalls.isEmpty)
        XCTAssertNotNil(state.errorMessage)
    }

    func test_send_backgroundExpirationDuringToolCall_clearsLiveToolCalls() async throws {
        // Given
        agent.events = [.toolCallStarted(ToolCall(
            id: "call", type: "function", function: ToolCallFunction(name: "get_current_datetime", arguments: "{}")
        ))]
        agent.waitsForCancellation = true
        let sut = makeViewModel()
        sut.send(.inputChanged("Question"))
        sut.send(.sendTapped)
        let task = try XCTUnwrap(sut.streamTask)
        // The agent starts before its first event reaches the state, so wait for the tool call itself.
        let deadline = ContinuousClock.now + .seconds(5)
        while liveToolCallCount(in: sut) == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(liveToolCallCount(in: sut), 1)

        // When
        background.expire()
        await task.value
        _ = await sut.persistenceTask?.value

        // Then
        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertTrue(state.liveAgentToolCalls.isEmpty)
        XCTAssertTrue(state.activeToolCallIds.isEmpty)
    }

    func test_applyAgentEvent_budgetWarning_addsInformationalNoticeWithoutAddingMessage() {
        // Given
        let sut = makeViewModel()
        let assistant = ChatMessage(role: .assistant, content: "")
        var state = ChatViewModel.LoadedState(messages: [assistant], isStreaming: true)
        let warning = "Agent loop runway: rounds left: 2, tool calls left: 5, minutes left: 1."

        // When
        sut.applyAgentEvent(.budgetWarning(warning), to: &state, assistantMessageId: assistant.id)
        let listState = ChatMessageListState(loadedState: state)

        // Then
        XCTAssertEqual(state.messages.map(\.id), [assistant.id])
        XCTAssertEqual(state.agentNotices.count, 1)
        XCTAssertTrue(listState.items.contains { item in
            if case .notice(_, let text, let symbolName) = item {
                return text == warning && symbolName == "info.circle"
            }
            return false
        })
    }

    func test_applyAgentEvent_budgetWarning_staysBesideTheLatestToolRoundAheadOfTheReply() {
        // Given — a finished tool round in an earlier turn and one in this turn
        let sut = makeViewModel()
        let call = ToolCall(id: "call", type: "function", function: .init(name: "noop", arguments: "{}"))
        let rounds = (0..<2).map { _ in ChatMessage(role: .assistant, content: "", toolCalls: [call]) }
        let user = ChatMessage(role: .user, content: "Again")
        let reply = ChatMessage(role: .assistant, content: "Reply")
        var state = ChatViewModel.LoadedState(messages: [rounds[0], user, reply], isStreaming: true)

        // When
        sut.applyAgentEvent(.budgetWarning("First"), to: &state, assistantMessageId: reply.id)
        sut.applyAgentEvent(.transcriptAppended([rounds[1]]), to: &state, assistantMessageId: reply.id)
        sut.applyAgentEvent(.budgetWarning("Second"), to: &state, assistantMessageId: reply.id)

        // Then
        XCTAssertEqual(state.agentNotices.map(\.afterMessageID), [user.id, rounds[1].id])
        let items = ChatMessageListState(loadedState: state).items.map(\.id)
        XCTAssertEqual(items.last, reply.id.uuidString)
    }

    func test_applyAgentEvent_budgetExhausted_appendsFinalExplanationToAssistant() {
        // Given
        let sut = makeViewModel()
        let assistant = ChatMessage(role: .assistant, content: "")
        var state = ChatViewModel.LoadedState(messages: [assistant], isStreaming: true)
        let explanation = "The agent stopped because its tool-call budget ran out after 50 tool calls."

        // When
        sut.applyAgentEvent(.budgetExhausted(explanation), to: &state, assistantMessageId: assistant.id)

        // Then
        XCTAssertEqual(state.messages.count, 1)
        XCTAssertEqual(state.messages[0].content, explanation)
        XCTAssertTrue(state.agentNotices.isEmpty)
    }

    func test_send_budgetExhaustion_endsWithFinalMessageInsteadOfError() async throws {
        // Given
        let explanation = "The agent stopped because its tool-call budget ran out after 50 tool calls."
        agent.events = [.budgetExhausted(explanation)]
        agent.error = AgentStreamError.iterationLimitReached
        let sut = makeViewModel()

        // When
        let state = try await send(sut)

        // Then
        XCTAssertEqual(state.messages.last?.content, explanation)
        XCTAssertNil(state.errorMessage)
        XCTAssertFalse(state.isStreaming)
        XCTAssertEqual(background.completionResults, [true])
    }

    // MARK: - Private

    private func send(_ sut: ChatViewModel) async throws -> ChatViewModel.LoadedState {
        sut.send(.inputChanged("Question"))
        sut.send(.sendTapped)
        let task = try XCTUnwrap(sut.streamTask)
        await task.value
        guard case .loaded(let state) = sut.state else { throw APIError.invalidResponse }
        return state
    }

    private func liveToolCallCount(in sut: ChatViewModel) -> Int {
        guard case .loaded(let state) = sut.state else { return 0 }
        return state.liveAgentToolCalls.count
    }

    private func makeViewModel(
        isPrivateChat: Bool = true,
        agentStreamUseCase: (any AgentStreamUseCaseProtocol)? = nil
    ) -> ChatViewModel {
        let model = LLMModel(id: "test", capabilities: [.functionCalling])
        let settings = MockSettingsManager()
        let sut = ChatViewModel(
            isPrivateChat: isPrivateChat,
            state: .loaded(.init(selectedModel: model, availableModels: [model])),
            fetchModelsUseCase: MockFetchModelsUseCase(),
            attachmentRepository: MockAttachmentRepository(),
            streamMessageUseCase: MockStreamMessageUseCase(),
            agentStreamUseCase: agentStreamUseCase ?? agent,
            webSearchUseCase: MockWebSearchUseCase(),
            saveConversationUseCase: save,
            getChatPreferencesUseCase: MockGetChatPreferencesUseCase(),
            saveSelectedModelUseCase: MockSaveSelectedModelUseCase(),
            fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
            settingsManager: settings,
            getUserProfileContextUseCase: MockGetUserProfileContextUseCase(),
            getMemoryContextUseCase: MockGetMemoryContextUseCase(),
            memoryManager: MockMemoryManager(),
            triggerHapticFeedbackUseCase: MockTriggerHapticFeedbackUseCase(),
            streamingBackgroundUseCase: background,
            notifyStreamingCompletedUseCase: MockNotifyStreamingCompletedUseCase(),
            compactConversationUseCase: MockCompactConversationUseCase()
        )
        viewModels.append(sut)
        return sut
    }
}

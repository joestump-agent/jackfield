//
//  ChatViewModelTests+Helpers.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/15/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// MARK: - Helpers

extension ChatViewModelTests {
    /// Yields until `condition` holds, or fails after a wall-clock bound. A fixed number of yields is not a bound:
    /// work that leaves the main actor can need more turns than that on a stalled CI runner.
    func waitUntil(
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

    func loadChat(_ chat: ChatViewModel, file: StaticString = #filePath, line: UInt = #line) async {
        chat.send(.viewAppeared)
        await waitUntil({
            if case .loaded = chat.state { return true }
            return false
        }, file: file, line: line)
    }

    func requireLoadedState(of chat: ChatViewModel) throws -> ChatViewModel.LoadedState {
        try XCTUnwrap({
            if case .loaded(let current) = chat.state { return current }
            return nil
        }(), "Expected loaded state")
    }

    /// Sends `event` and waits for the response stream it starts to release its background task, which happens
    /// only after the final assistant message is published. The bound is generous because hosted CI runners stall
    /// for seconds at a time; a passing run returns as soon as the stream ends.
    func sendAndWaitForStreamToEnd(
        _ chat: ChatViewModel,
        background: MockStreamingBackgroundUseCase,
        event: ChatViewModel.Event = .sendTapped
    ) async {
        let ended = expectation(description: "Stream released its background task")
        background.onEnd = { _ in ended.fulfill() }
        chat.send(event)
        await fulfillment(of: [ended], timeout: 10)
        background.onEnd = nil
    }

    /// Builds an agent-capable chat from this suite's doubles, so a send reads no user settings,
    /// writes no shared draft or attachment storage, and queries no system notification service.
    func makeIsolatedAgentViewModel(
        agent: MockAgentStreamUseCase,
        background: MockStreamingBackgroundUseCase = MockStreamingBackgroundUseCase(),
        notification: MockNotifyStreamingCompletedUseCase = MockNotifyStreamingCompletedUseCase()
    ) throws -> ChatViewModel {
        ChatViewModel(
            draftStore: try makeTemporaryChatDraftStore(),
            fetchModelsUseCase: mockFetchModels,
            prepareImageAttachmentUseCase: mockPrepareImageAttachment,
            attachmentRepository: mockAttachmentRepository,
            streamMessageUseCase: mockStreamMessage,
            agentStreamUseCase: agent,
            webSearchUseCase: mockWebSearch,
            saveConversationUseCase: mockSaveConversation,
            exportConversationUseCase: mockExportConversation,
            branchConversationUseCase: mockBranchConversation,
            getChatPreferencesUseCase: mockGetChatPreferences,
            saveSelectedModelUseCase: mockSaveSelectedModel,
            setWebSearchEnabledUseCase: mockSetWebSearchEnabled,
            fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
            settingsManager: MockSettingsManager(),
            resolveAudioModelIdsUseCase: mockResolveAudioModelIds,
            getUserProfileContextUseCase: mockGetUserProfileContext,
            getMemoryContextUseCase: mockGetMemoryContext,
            conversationHistoryUseCase: MockConversationHistoryUseCase(),
            memoryManager: MockMemoryManager(),
            getConversationStartersUseCase: mockGetConversationStarters,
            playAudioUseCase: mockPlayAudio,
            recordAudioUseCase: MockRecordAudioUseCase(),
            triggerHapticFeedbackUseCase: MockTriggerHapticFeedbackUseCase(),
            streamingBackgroundUseCase: background,
            notifyStreamingCompletedUseCase: notification,
            compactConversationUseCase: mockCompactConversation,
            reminderScheduler: MockReminderScheduler()
        )
    }
}

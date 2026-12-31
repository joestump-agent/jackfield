//
//  ChatViewModelSaveQueueTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/31/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatViewModelSaveQueueTests: XCTestCase {
    // MARK: - Properties

    private let agent = MockAgentStreamUseCase()
    private let save = MockSaveConversationUseCase()
    private var gate = TestAsyncGate()
    private var viewModels: [ChatViewModel] = []

    // MARK: - Setup

    override func tearDown() async throws {
        await gate.open()
        for viewModel in viewModels {
            let task = viewModel.streamTask
            viewModel.send(.viewDisappeared)
            viewModel.errorDismissTask?.cancel()
            viewModel.mcpSettingsObservationTask?.cancel()
            await task?.value
            _ = await viewModel.persistenceTask?.value
        }
        viewModels = []
        try await super.tearDown()
    }

    // MARK: - Tests — Merging

    func test_tenQuickChanges_whileOneSaves_causeTwoSavesThatHoldThemAll() async throws {
        // Given
        let folderID = UUID()
        let sut = try makeViewModel(conversation: Conversation(modelId: "test"), folderID: folderID)
        holdFirstSave()

        // When
        let first = append("0", to: sut)
        await waitUntil { self.save.executeCallCount == 1 }
        let others = (1..<10).map { append("\($0)", to: sut) }
        await gate.open()

        // Then: everyone who asked for a save learns that its change is stored.
        for task in [first] + others {
            let result = await task?.value
            XCTAssertEqual(result?.didPersist, true)
        }
        XCTAssertEqual(save.executeCallCount, 2)
        XCTAssertEqual(save.savedConversations.first?.messages.map(\.content), ["0"])
        XCTAssertEqual(save.savedConversations.last?.messages.map(\.content), (0..<10).map(String.init))
        XCTAssertEqual(save.expectedBases.last??.messages.map(\.content), ["0"])
        XCTAssertEqual(save.creationPlacements, [.folder(folderID), nil])
        XCTAssertNil(sut.persistenceTask)
        XCTAssertNil(sut.waitingPersistence)
    }

    func test_changesBeforeTheFirstSaveStarts_keepTheFolderOfANewChat() async throws {
        // Given
        let folderID = UUID()
        let sut = try makeViewModel(conversation: Conversation(modelId: "test"), folderID: folderID)

        // When
        append("0", to: sut)
        sut.initialFolderID = nil
        let result = await append("1", to: sut)?.value

        // Then
        XCTAssertEqual(result?.didPersist, true)
        XCTAssertEqual(save.savedConversations.map { $0.messages.count }, [2])
        XCTAssertEqual(save.creationPlacements, [.folder(folderID)])
    }

    func test_changesToAnotherChat_doNotReplaceAWaitingSave() async throws {
        // Given
        let left = Conversation(modelId: "test")
        let opened = Conversation(modelId: "test")
        let sut = try makeViewModel(conversation: left)
        holdFirstSave()
        append("0", to: sut)
        await waitUntil { self.save.executeCallCount == 1 }
        append("1", to: sut)

        // When
        sut.send(.conversationLoaded(opened))
        let last = append("other", to: sut)
        await gate.open()
        _ = await last?.value

        // Then
        XCTAssertEqual(save.savedConversations.map(\.id), [left.id, left.id, opened.id])
        XCTAssertEqual(save.savedConversations.map { $0.messages.map(\.content) }, [["0"], ["0", "1"], ["other"]])
    }

    // MARK: - Tests — Failures

    func test_newestSnapshotFails_storesTheOneItReplacedAndReportsTheFailure() async throws {
        // Given
        let sut = try makeViewModel(conversation: Conversation(modelId: "test"))
        save.asyncExecuteHandler = { [gate] conversation, _, call in
            if call == 1 { await gate.wait() }
            if conversation.messages.last?.content == "2" { throw CloudSyncError.missingAttachment }
            return conversation
        }
        append("0", to: sut)
        await waitUntil { self.save.executeCallCount == 1 }

        // When
        let replaced = append("1", to: sut)
        let newest = append("2", to: sut)
        await gate.open()

        // Then
        let replacedResult = await replaced?.value
        let newestResult = await newest?.value
        XCTAssertEqual(replacedResult?.didPersist, false)
        XCTAssertEqual(newestResult?.didPersist, false)
        XCTAssertEqual(sut.persistenceBase?.messages.map(\.content), ["0", "1"])

        // The next save still brings the change that failed.
        let retried = await append("3", to: sut)?.value
        XCTAssertEqual(retried?.didPersist, true)
        XCTAssertEqual(sut.persistenceBase?.messages.map(\.content), ["0", "1", "2", "3"])
    }

    func test_saveUnderWayFails_waitingSaveStillBringsItsChange() async throws {
        // Given
        let original = Conversation(modelId: "test", messages: [ChatMessage(role: .user, content: "Original")])
        let sut = try makeViewModel(conversation: original)
        save.asyncExecuteHandler = { [gate] conversation, _, call in
            guard call == 1 else { return conversation }
            await gate.wait()
            throw CloudSyncError.missingAttachment
        }

        // When
        let failing = append("0", to: sut)
        await waitUntil { self.save.executeCallCount == 1 }
        let waiting = append("1", to: sut)
        await gate.open()

        // Then
        let failed = await failing?.value
        let stored = await waiting?.value
        XCTAssertEqual(failed?.didPersist, false)
        XCTAssertEqual(stored?.didPersist, true)
        XCTAssertEqual(save.executeCallCount, 2)
        XCTAssertEqual(save.expectedBases.last??.messages.map(\.content), ["Original"])
        XCTAssertEqual(sut.persistenceBase?.messages.map(\.content), ["Original", "0", "1"])
    }

    func test_resetWhileASaveWaits_storesNothingMore() async throws {
        // Given
        let sut = try makeViewModel(conversation: Conversation(modelId: "test"))
        holdFirstSave()
        append("0", to: sut)
        await waitUntil { self.save.executeCallCount == 1 }
        let waiting = append("1", to: sut)

        // When
        sut.resetAfterAppDataReset()
        await gate.open()
        let result = await waiting?.value

        // Then
        XCTAssertEqual(result?.didPersist, false)
        XCTAssertEqual(save.executeCallCount, 1)
        XCTAssertNil(sut.waitingPersistence)
    }

    // MARK: - Tests — Turns

    /// What a kill leaves behind: the first round is written at once, and as soon as that save ends the next one
    /// writes every round that came in the meantime, where saving each in turn would only have reached the second.
    func test_turnWithSlowSave_goesOnAndSavesEveryRoundRightAfter() async throws {
        // Given
        agent.events = [round(0)]
        agent.waitsForCancellation = true
        let sut = try makeViewModel(conversation: Conversation(modelId: "test"))
        holdFirstSave()
        sut.send(.inputChanged("Question"))
        sut.send(.sendTapped)
        await waitUntil { self.save.executeCallCount == 1 }
        XCTAssertEqual(roundCount(in: save.savedConversations.last), 1)

        // When
        let continuation = try XCTUnwrap(agent.activeContinuation)
        for index in 1..<10 { continuation.yield(round(index)) }
        await waitUntil { self.roundCount(in: sut) == 10 }

        // Then: the save under way did not hold the turn up.
        XCTAssertEqual(roundCount(in: sut), 10)
        XCTAssertEqual(save.executeCallCount, 1)
        await gate.open()
        await waitUntil { sut.persistenceTask == nil }
        XCTAssertEqual(save.executeCallCount, 2)
        XCTAssertEqual(roundCount(in: save.savedConversations.last), 10)

        // The end of the turn waits for the save that holds the answer.
        continuation.yield(.token("Answer"))
        continuation.yield(.completed)
        continuation.finish()
        await sut.streamTask?.value
        XCTAssertEqual(save.savedConversations.last?.messages.last?.content, "Answer")
        XCTAssertNil(sut.persistenceTask)
    }

    // MARK: - Tests — Rebase

    func test_rebase_changesOnBothSides_keepsEachMessageOnce() async throws {
        // Given
        let sut = try makeViewModel(conversation: Conversation(modelId: "test"))
        let base = Conversation(modelId: "test", messages: (0..<4).map {
            ChatMessage(role: .user, content: "\($0)")
        })
        var incoming = base
        incoming.messages[1].content = "local"
        incoming.messages.append(ChatMessage(role: .assistant, content: "new"))
        var current = base
        current.messages[2].isFavourite = true

        // When
        let result = try sut.rebasePersistenceConversation(incoming, base: base, onto: current)

        // Then
        XCTAssertEqual(result.messages.map(\.content), ["0", "local", "2", "3", "new"])
        XCTAssertEqual(result.messages.map(\.isFavourite), [false, false, true, false, false])
    }
}

// MARK: - Private

private extension ChatViewModelSaveQueueTests {
    func holdFirstSave() {
        save.asyncExecuteHandler = { [gate] conversation, _, call in
            if call == 1 { await gate.wait() }
            return conversation
        }
    }

    @discardableResult
    func append(_ text: String, to sut: ChatViewModel) -> Task<ChatViewModel.PersistenceResult, Never>? {
        guard case .loaded(var state) = sut.state else { return nil }
        state.messages.append(ChatMessage(role: .user, content: text))
        sut.state = .loaded(state)
        return sut.scheduleConversationPersistence()
    }

    func round(_ index: Int) -> AgentEvent {
        let call = ToolCall(
            id: "call-\(index)", type: "function", function: ToolCallFunction(name: "lookup", arguments: "{}")
        )
        return .transcriptAppended([
            ChatMessage(role: .assistant, content: "", toolCalls: [call]),
            ChatMessage(role: .tool, content: "Result", toolCallId: call.id, toolName: "lookup")
        ])
    }

    func roundCount(in conversation: Conversation?) -> Int {
        conversation?.messages.count { $0.role == .tool } ?? 0
    }

    func roundCount(in sut: ChatViewModel) -> Int {
        guard case .loaded(let state) = sut.state else { return 0 }
        return state.messages.count { $0.role == .tool }
    }

    func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition())
    }

    func makeViewModel(conversation: Conversation, folderID: UUID? = nil) throws -> ChatViewModel {
        let model = LLMModel(id: "test", capabilities: [.functionCalling])
        let sut = ChatViewModel(
            initialFolderID: folderID,
            draftStore: try makeTemporaryChatDraftStore(),
            state: .loaded(.init(
                conversation: conversation, messages: conversation.messages,
                selectedModel: model, availableModels: [model]
            )),
            fetchModelsUseCase: MockFetchModelsUseCase(),
            attachmentRepository: MockAttachmentRepository(),
            agentStreamUseCase: agent,
            webSearchUseCase: MockWebSearchUseCase(),
            saveConversationUseCase: save,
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
}

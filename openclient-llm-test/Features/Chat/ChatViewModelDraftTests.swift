//
//  ChatViewModelDraftTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 29/11/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Observation
import XCTest
@testable import openclient_llm

@MainActor
final class ChatViewModelDraftTests: XCTestCase {
    private var store: ChatDraftStore!

    override func setUp() async throws {
        try await super.setUp()
        store = try makeTemporaryChatDraftStore()
    }

    func test_editComposerText_afterTypingStops_savesLatestEditWithoutLeavingTheChat() async throws {
        let conversation = existingChat()
        let sut = await openChat(conversation)
        sut.editComposerText("First")
        sut.editComposerText("First and second")

        await sut.draftSaveTask?.value
        await waitUntil { sut.pendingDrafts.isEmpty }

        XCTAssertEqual(try savedRecord(for: conversation.id)?.text, "First and second")
        XCTAssertEqual(sut.composerText, "First and second")
    }

    func test_flushDraft_backgroundBeforeDebounce_restoresExactTextOnReopen() async throws {
        let conversation = existingChat()
        let sut = await openChat(conversation)
        let text = "  Unsent\nsecond line  "
        sut.editComposerText(text)

        sut.flushDraft()

        XCTAssertEqual(sut.composerText, text)
        XCTAssertEqual(try savedRecord(for: conversation.id)?.text, text)
        let reopened = await openChat(conversation)
        XCTAssertEqual(reopened.composerText, text)
    }

    func test_flushDraft_remoteDeletionBeforeFirstSave_doesNotResurrectPendingComposerText() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let conversation = existingChat()
        try harness.deviceA.writeConversation(conversation)
        let upload = await harness.deviceA.conversations.synchronize()
        let download = await harness.deviceB.conversations.synchronize()
        XCTAssertEqual(upload, .synchronized)
        XCTAssertEqual(download, .synchronized)
        store = ChatDraftStore(baseDirectory: harness.deviceB.documentsURL, notificationCenter: NotificationCenter())
        let chats = try await harness.deviceB.conversations.loadLocal()
        let sut = await openChat(try XCTUnwrap(chats.first))
        sut.editComposerText("Only in memory")
        sut.draftSaveTask?.cancel()
        XCTAssertNil(try savedRecord(for: conversation.id))

        // When
        try await harness.deviceA.cloudDataManagement.deleteConversation(id: conversation.id)
        let deletion = await harness.deviceB.conversations.synchronize()
        XCTAssertEqual(deletion, .synchronized)
        sut.flushDraft()

        // Then
        XCTAssertNil(try savedRecord(for: conversation.id))
        let repeatSync = await harness.deviceB.conversations.synchronize()
        XCTAssertEqual(repeatSync, .synchronized)
        XCTAssertNil(try harness.deviceB.cloud.loadConversationSyncSnapshot().drafts[conversation.id])
    }

    func test_conversationLoaded_withPendingEdit_keepsEachChatsOwnText() async throws {
        let first = existingChat()
        let second = existingChat()
        try store.save(text: "Second draft", for: second.id)
        let sut = await openChat(first)
        sut.editComposerText("First draft")

        sut.send(.conversationLoaded(second))
        await sut.draftLoadTask?.value
        sut.editComposerText("Late edit for the first chat", for: first.id)

        XCTAssertEqual(sut.composerText, "Second draft")
        XCTAssertEqual(try savedRecord(for: first.id)?.text, "First draft")
        sut.editComposerText("Edited second")
        sut.send(.conversationLoaded(first))
        await sut.draftLoadTask?.value
        XCTAssertEqual(sut.composerText, "First draft")
        XCTAssertEqual(try savedRecord(for: second.id)?.text, "Edited second")
    }

    func test_sendTapped_beforeDebounce_sendsLatestTextAndClearsSavedDraft() async throws {
        let conversation = existingChat()
        try store.save(text: "Hello", for: conversation.id)
        let sut = await openChat(conversation)
        sut.editComposerText("Hello!")

        sut.send(.sendTapped)

        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded chat") }
        XCTAssertEqual(state.messages.last(where: { $0.role == .user })?.content, "Hello!")
        XCTAssertEqual(sut.composerText, "")
        XCTAssertEqual(try savedRecord(for: conversation.id)?.text, "")
        await sut.streamTask?.value
        sut.flushDraft()
        XCTAssertEqual(try savedRecord(for: conversation.id)?.text, "")
    }

    func test_sendTapped_withoutModelBeforeDebounce_preservesLatestText() async throws {
        let conversation = existingChat()
        try store.save(text: "Hello", for: conversation.id)
        let sut = await openChat(conversation, models: [])
        sut.editComposerText("Hello!")

        sut.send(.sendTapped)

        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded chat") }
        XCTAssertEqual(state.messages, conversation.messages)
        XCTAssertEqual(sut.composerText, "Hello!")
        sut.flushDraft()
        XCTAssertEqual(try savedRecord(for: conversation.id)?.text, "Hello!")
    }

    func test_viewDisappeared_afterManualClear_persistsClearWithoutSending() async throws {
        let conversation = existingChat()
        try store.save(text: "Discard me", for: conversation.id)
        let previous = try XCTUnwrap(try savedRecord(for: conversation.id))
        let sut = await openChat(conversation)
        XCTAssertEqual(sut.composerText, previous.text)

        sut.editComposerText("")
        sut.send(.viewDisappeared)

        let cleared = try XCTUnwrap(try savedRecord(for: conversation.id))
        XCTAssertEqual(cleared.text, "")
        XCTAssertGreaterThan(cleared.updatedAt, previous.updatedAt)
        let reopened = await openChat(conversation)
        XCTAssertEqual(reopened.composerText, "")
    }

    func test_flushDraft_inPrivateChat_neitherRestoresNorReplacesStoredText() async throws {
        let conversation = existingChat()
        try store.save(text: "Regular draft", for: conversation.id)
        let previous = try savedSnapshot()
        let sut = await openChat(conversation, isPrivate: true)
        XCTAssertEqual(sut.composerText, "")

        sut.editComposerText("Private draft")
        sut.flushDraft()

        XCTAssertEqual(sut.composerText, "Private draft")
        XCTAssertEqual(try savedSnapshot(), previous)
    }

    func test_flushDraft_inNewChatWithoutConversation_keepsTextInMemoryOnly() async throws {
        let sut = await openChat(nil)
        sut.editComposerText("New draft")

        sut.flushDraft()

        XCTAssertEqual(sut.composerText, "New draft")
        XCTAssertTrue(try savedSnapshot().isEmpty)
    }

    func test_flushDraft_inNewChatOpenedFromHistory_doesNotPersistDraftForProvisionalID() async throws {
        let provisional = Conversation(modelId: "chat")
        let sut = await openChat(provisional)
        sut.editComposerText("Before first send")

        sut.flushDraft()

        XCTAssertEqual(sut.composerText, "Before first send")
        XCTAssertTrue(try savedSnapshot().isEmpty)
    }

    func test_refreshDraft_afterDownload_updatesComposerUnlessLocalEditIsPending() async throws {
        let conversation = existingChat()
        let sut = await openChat(conversation)
        let first = ChatDraftRecord(conversationId: conversation.id, text: "Downloaded", updatedAt: Date())
        XCTAssertTrue(try store.replace([conversation.id: first], ifUnchangedFrom: [:]))

        sut.refreshDraft(for: UUID())
        await sut.draftLoadTask?.value
        XCTAssertEqual(sut.composerText, "")
        sut.refreshDraft(for: conversation.id)
        await sut.draftLoadTask?.value
        XCTAssertEqual(sut.composerText, "Downloaded")
        sut.editComposerText("Pending local edit")
        let second = ChatDraftRecord(
            conversationId: conversation.id, text: "New download", updatedAt: first.updatedAt.addingTimeInterval(1)
        )
        let previous = try savedSnapshot()
        XCTAssertTrue(try store.replace([conversation.id: second], ifUnchangedFrom: previous))
        sut.refreshDraft(for: conversation.id)
        await sut.draftLoadTask?.value

        XCTAssertEqual(sut.composerText, "Pending local edit")
        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded chat") }
        XCTAssertNotEqual(state.inputText, "New download")
        sut.flushDraft()
        XCTAssertEqual(try savedRecord(for: conversation.id)?.text, "Pending local edit")
    }

    // MARK: - Tests — Background access

    func test_drafts_whileTheFileIsBusy_doNotHoldUpTheMainThread() async throws {
        // Given: a sync holds the file. Waiting for it here would never end.
        let first = existingChat()
        let second = existingChat()
        try store.save(text: "Second draft", for: second.id)
        let sut = await openChat(first)

        // When
        ChatDraftStore.fileLock.withLock {
            sut.editComposerText("First draft")
            sut.flushDraft()
            sut.send(.conversationLoaded(second))
            sut.refreshDraft()
        }
        await sut.draftLoadTask?.value

        // Then
        XCTAssertEqual(sut.composerText, "Second draft")
        XCTAssertEqual(try savedRecord(for: first.id)?.text, "First draft")
    }

    /// Suspension waits for the saves to finish, and so does quitting. Neither may need the main actor for it, since
    /// this test, like the end of the app, does not give it back in between.
    func test_flushDraft_rightBeforeSuspension_isOnDiskForTheNextLaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        store = ChatDraftStore(baseDirectory: directory, notificationCenter: NotificationCenter())
        let conversation = existingChat()
        let sut = await openChat(conversation)
        sut.editComposerText("Typed right before leaving")

        sut.flushDraft()
        ChatDraftStore.finishBackgroundSaves()

        let nextLaunch = ChatDraftStore(baseDirectory: directory, notificationCenter: NotificationCenter())
        XCTAssertEqual(try nextLaunch.record(for: conversation.id)?.text, "Typed right before leaving")
    }

    func test_editComposerText_afterTypingStops_leavesTheChatStateAlone() async throws {
        let sut = await openChat(existingChat())
        let state = sut.state
        sut.editComposerText("Draft")

        await sut.draftSaveTask?.value
        await waitUntil { sut.pendingDrafts.isEmpty }

        XCTAssertEqual(sut.state, state)
        XCTAssertEqual(sut.composerText, "Draft")
    }

    func test_save_namesTheChatThatMadeTheChange() async throws {
        let center = NotificationCenter()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        store = ChatDraftStore(baseDirectory: directory, notificationCenter: center)
        let conversation = existingChat()
        let sut = await openChat(conversation)
        let origin = sut.draftOrigin
        let posted = expectation(forNotification: .chatDraftsDidChange, object: nil, notificationCenter: center) {
            $0.object as? UUID == conversation.id && $0.userInfo?[ChatDraftStore.originKey] as? UUID == origin
        }

        sut.editComposerText("Draft")
        sut.flushDraft()

        await fulfillment(of: [posted], timeout: 5)
    }

    func test_typingBeforeTheSavedDraftArrives_goesOnFromIt() async throws {
        let first = existingChat()
        let second = existingChat()
        try store.save(text: "Saved ", for: second.id)
        let sut = await openChat(first)

        ChatDraftStore.fileLock.withLock {
            sut.send(.conversationLoaded(second))
            sut.editComposerText("typed")
        }
        await sut.draftLoadTask?.value

        XCTAssertEqual(sut.composerText, "Saved typed")
        sut.flushDraft()
        XCTAssertEqual(try savedRecord(for: second.id)?.text, "Saved typed")
    }

    func test_leavingBeforeTheSavedDraftArrives_keepsItInFrontOfTheTypedText() async throws {
        let first = existingChat()
        let second = existingChat()
        try store.save(text: "Saved ", for: second.id)
        let sut = await openChat(first)

        ChatDraftStore.fileLock.withLock {
            sut.send(.conversationLoaded(second))
            sut.editComposerText("typed")
            sut.send(.conversationLoaded(first))
        }

        XCTAssertEqual(try savedRecord(for: second.id)?.text, "Saved typed")
        await sut.draftLoadTask?.value
        XCTAssertEqual(sut.composerText, "")
    }

    func test_flushDraft_fileCannotBeRead_keepsTheTextForTheNextSave() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        store = ChatDraftStore(baseDirectory: directory, notificationCenter: NotificationCenter())
        let conversation = existingChat()
        let sut = await openChat(conversation)
        let file = directory.appendingPathComponent("ChatDrafts.json")
        try Data("invalid".utf8).write(to: file)

        sut.editComposerText("Keep me")
        sut.flushDraft()
        await waitUntil { sut.pendingDrafts[conversation.id]?.saveID == nil }
        XCTAssertEqual(sut.composerText, "Keep me")
        try FileManager.default.removeItem(at: file)
        sut.flushDraft()

        XCTAssertEqual(try savedRecord(for: conversation.id)?.text, "Keep me")
    }

    // MARK: - Helpers

    private func existingChat() -> Conversation {
        Conversation(modelId: "chat", messages: [ChatMessage(role: .user, content: "Previous message")])
    }

    private func openChat(
        _ conversation: Conversation?,
        isPrivate: Bool = false,
        models: [LLMModel] = [LLMModel(id: "chat")]
    ) async -> ChatViewModel {
        let fetchModels = MockFetchModelsUseCase()
        fetchModels.result = .success(models)
        let sut = ChatViewModel(
            conversation: conversation,
            isPrivateChat: isPrivate,
            draftStore: store,
            fetchModelsUseCase: fetchModels,
            attachmentRepository: MockAttachmentRepository(),
            streamMessageUseCase: MockStreamMessageUseCase(),
            saveConversationUseCase: MockSaveConversationUseCase(),
            getChatPreferencesUseCase: MockGetChatPreferencesUseCase(),
            fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
            settingsManager: MockSettingsManager(),
            resolveAudioModelIdsUseCase: MockResolveAudioModelIdsUseCase(),
            getUserProfileContextUseCase: MockGetUserProfileContextUseCase(),
            getMemoryContextUseCase: MockGetMemoryContextUseCase(),
            memoryManager: MockMemoryManager(),
            getConversationStartersUseCase: MockGetConversationStartersUseCase(),
            recordAudioUseCase: MockRecordAudioUseCase(),
            triggerHapticFeedbackUseCase: MockTriggerHapticFeedbackUseCase(),
            streamingBackgroundUseCase: MockStreamingBackgroundUseCase(),
            notifyStreamingCompletedUseCase: MockNotifyStreamingCompletedUseCase()
        )
        sut.send(.viewAppeared)
        let loaded = expectation(description: "Initial chat state loaded")
        withObservationTracking {
            _ = sut.state
        } onChange: {
            loaded.fulfill()
        }
        await fulfillment(of: [loaded], timeout: 2)
        await waitUntil {
            if case .loaded = sut.state { return true }
            return false
        }
        await sut.draftLoadTask?.value
        return sut
    }

    private func savedRecord(for id: UUID) throws -> ChatDraftRecord? {
        ChatDraftStore.finishBackgroundSaves()
        return try store.record(for: id)
    }

    private func savedSnapshot() throws -> ChatDraftStore.Snapshot {
        ChatDraftStore.finishBackgroundSaves()
        return try store.snapshot()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition())
    }
}

extension XCTestCase {
    func makeTemporaryChatDraftStore() throws -> ChatDraftStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            // A save still writing into the folder would make its removal fail.
            ChatDraftStore.finishBackgroundSaves()
            try FileManager.default.removeItem(at: directory)
        }
        return ChatDraftStore(baseDirectory: directory, notificationCenter: NotificationCenter())
    }
}

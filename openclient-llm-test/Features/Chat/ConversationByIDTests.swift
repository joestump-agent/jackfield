//
//  ConversationByIDTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/31/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// What needs one chat reads that chat, not the library.
@MainActor
final class ConversationByIDTests: XCTestCase {
    // MARK: - Properties

    private var directory: URL!
    private var cloud: MockCloudSyncManager!
    private var settings: MockSettingsManager!
    private var storage: ConversationStorage!
    private var repository: ConversationRepository!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        cloud = MockCloudSyncManager()
        settings = MockSettingsManager()
        settings.isCloudSyncEnabled = true
        storage = ConversationStorage(cloudSyncManager: cloud, baseDirectory: directory)
        repository = ConversationRepository(settingsManager: settings, storage: storage)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        repository = nil
        storage = nil
        settings = nil
        cloud = nil
        directory = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Spotlight and links

    func test_spotlight_savedChat_decodesOneChatWithoutSync() async throws {
        // Given
        let chats = try await saveChats(5)
        let sut = HomeViewModel(loadConversationsUseCase: LoadConversationsUseCase(repository: repository))
        let recorder = WorkCounter.Recorder()

        // When
        WorkCounter.$recorder.withValue(recorder) { sut.send(.spotlightConversationRequested(chats[2].id)) }
        await waitUntil { sut.pendingConversation != nil }

        // Then
        XCTAssertEqual(sut.pendingConversation?.id, chats[2].id)
        XCTAssertEqual(recorder.count(of: .conversationDecode), 1)
        XCTAssertEqual(cloud.loadConversationsCallCount, 0)
    }

    func test_spotlight_chatOnlyInICloud_opensAfterASync() async throws {
        // Given
        try await saveChats(1)
        let elsewhere = Conversation(title: "Elsewhere", modelId: "gpt-5", messages: Self.messages)
        cloud.cloudConversations = [elsewhere]
        let sut = HomeViewModel(loadConversationsUseCase: LoadConversationsUseCase(repository: repository))

        // When
        sut.send(.spotlightConversationRequested(elsewhere.id))
        await waitUntil { sut.pendingConversation != nil }

        // Then
        XCTAssertEqual(sut.pendingConversation?.id, elsewhere.id)
        XCTAssertGreaterThan(cloud.loadConversationsCallCount, 0)
    }

    func test_spotlight_deletedChat_doesNotOpen() async throws {
        // Given
        let chats = try await saveChats(2)
        try await storage.delete(chats[0].id, synchronize: false)
        let sut = HomeViewModel(loadConversationsUseCase: LoadConversationsUseCase(repository: repository))

        // When
        sut.send(.spotlightConversationRequested(chats[0].id))
        await sut.openChatTask?.value

        // Then
        XCTAssertNil(sut.pendingConversation)
    }

    func test_spotlight_secondRequest_replacesAFirstThatStillWaits() async throws {
        // Given: the first chat is not here, so its request waits for a sync.
        let missing = Conversation(title: "Missing", modelId: "gpt-5")
        let saved = Conversation(title: "Saved", modelId: "gpt-5")
        let load = SlowSyncLoadConversationsUseCase(local: [saved], synchronized: [missing, saved])
        let sut = HomeViewModel(loadConversationsUseCase: load)
        sut.send(.spotlightConversationRequested(missing.id))
        let first = sut.openChatTask
        await waitUntil { load.isSynchronizing }

        // When
        sut.send(.spotlightConversationRequested(saved.id))
        await sut.openChatTask?.value
        await load.gate.open()
        await first?.value

        // Then
        XCTAssertEqual(sut.pendingConversation?.id, saved.id)
    }

    // MARK: - Tests — Metadata

    func test_metadata_afterTheAutomaticRun_loadsNoChat() async throws {
        // Given
        let chat = try await saveChats(3)[0]
        try await repository.saveCustomizationLedgerRecord(
            CustomizationLedgerRecord(conversationId: chat.id, automaticRunCompleted: true)
        )

        // When
        let (result, decodes) = try await runMetadata(for: chat.id)

        // Then
        XCTAssertNil(result)
        XCTAssertEqual(decodes, 0)
    }

    func test_metadata_nothingToFill_loadsOneChat() async throws {
        // Given
        let chat = try await saveChats(3)[0]
        try await repository.saveCustomizationLedgerRecord(CustomizationLedgerRecord(
            conversationId: chat.id, isTitleUserOwned: true, areTagsUserOwned: true, isProjectUserOwned: true
        ))

        // When
        let (result, decodes) = try await runMetadata(for: chat.id)

        // Then
        XCTAssertEqual(result?.id, chat.id)
        XCTAssertEqual(decodes, 1)
        let record = try await repository.loadCustomizationLedgerRecord(for: chat.id)
        XCTAssertEqual(record?.automaticRunCompleted, true)
    }

    // MARK: - Tests — Get-conversation tool

    func test_historyMessages_loadsOneChat() async throws {
        // Given
        let chats = try await saveChats(4)
        let sut = ConversationHistoryUseCase(
            loadConversationsUseCase: LoadConversationsUseCase(repository: repository)
        )
        let recorder = WorkCounter.Recorder()

        // When
        let page = try await WorkCounter.$recorder.withValue(recorder) {
            try await sut.messages(conversationID: chats[1].id, limit: 10, offset: 0)
        }

        // Then
        XCTAssertEqual(page?.conversationId, chats[1].id)
        XCTAssertEqual(page?.messages.map(\.content), Self.messages.map(\.content))
        XCTAssertEqual(recorder.count(of: .conversationDecode), 1)
    }
}

// MARK: - Private

private extension ConversationByIDTests {
    static let messages = [
        ChatMessage(role: .user, content: "Question"), ChatMessage(role: .assistant, content: "Answer")
    ]

    @discardableResult
    func saveChats(_ count: Int) async throws -> [Conversation] {
        var chats: [Conversation] = []
        for index in 0..<count {
            let chat = Conversation(title: "Chat \(index)", modelId: "gpt-5", messages: Self.messages)
            try await storage.save(chat)
            chats.append(chat)
        }
        return chats
    }

    func runMetadata(for id: UUID) async throws -> (Conversation?, Int) {
        settings.selectedCustomizationModelId = "gpt-5"
        let sut = UpdateConversationMetadataUseCase(
            repository: repository,
            folderRepository: ConversationFolderRepository(repository: repository),
            settingsManager: settings
        )
        let recorder = WorkCounter.Recorder()
        let result = try await WorkCounter.$recorder.withValue(recorder) {
            try await sut.execute(conversationId: id, isAutomaticRun: true)
        }
        return (result, recorder.count(of: .conversationDecode))
    }

    func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition())
    }
}

/// Answers from the device at once and holds the synchronized load until the test ends it.
@MainActor
private final class SlowSyncLoadConversationsUseCase: LoadConversationsUseCaseProtocol {
    let gate = TestAsyncGate()
    private(set) var isSynchronizing = false
    private let local: [Conversation]
    private let synchronized: [Conversation]

    init(local: [Conversation], synchronized: [Conversation]) {
        self.local = local
        self.synchronized = synchronized
    }

    func execute() async throws -> [Conversation] {
        isSynchronizing = true
        await gate.wait()
        return synchronized
    }

    func executeLocally() async throws -> [Conversation] { local }

    func executeLocally(id: UUID) async throws -> Conversation? { local.first { $0.id == id } }

    func executeForBackup() async throws -> ConversationBackupSnapshot { throw CocoaError(.featureUnsupported) }
}

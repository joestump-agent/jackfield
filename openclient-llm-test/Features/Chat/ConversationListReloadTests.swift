//
//  ConversationListReloadTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How often the history is read again, and what the list shows while it is.
@MainActor
final class ConversationListReloadTests: XCTestCase {
    private var load: GatedLoadConversationsUseCase!
    private var folders: ListFolderStoreDouble!
    private var sut: ConversationListViewModel!

    override func setUp() async throws {
        try await super.setUp()
        load = GatedLoadConversationsUseCase()
        folders = ListFolderStoreDouble()
        sut = makeViewModel()
        // The observer has to be waiting before the first notification is posted.
        await settle()
    }

    override func tearDown() async throws {
        load.finishAll()
        await sut.lastReload?.value
        sut = nil
        folders = nil
        load = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Bursts

    func test_conversationDidUpdate_burstDuringReload_causesOneMoreReload() async {
        // Given: a reload that reads the chats.
        postUpdate()
        await waitUntil { self.load.pending.count == 1 }

        // When
        for _ in 0..<5 { postUpdate() }
        await settle()
        load.finishNext(with: [Conversation(title: "Old", modelId: "gpt-5")])
        await waitUntil { self.load.pending.count == 1 }
        load.finishNext(with: [Conversation(title: "New", modelId: "gpt-5")])
        await waitUntil { self.sut.conversations.map(\.title) == ["New"] }
        await settle()

        // Then
        XCTAssertEqual(load.callCount, 2)
        XCTAssertTrue(load.pending.isEmpty)
    }

    func test_reloadConversations_whileOneRuns_returnsAfterAReadThatStartedLater() async {
        // Given
        let first = Task { await sut.reloadConversations() }
        await waitUntil { self.load.pending.count == 1 }

        // When: a chat is saved after the running reload read the chats, and a reload asked for.
        var titlesAtReturn: [String]?
        let second = Task {
            await sut.reloadConversations()
            titlesAtReturn = sut.conversations.map(\.title)
        }
        await settle()
        XCTAssertEqual(load.callCount, 1)
        load.finishNext(with: [])
        await waitUntil { self.load.pending.count == 1 }
        XCTAssertNil(titlesAtReturn)
        load.finishNext(with: [Conversation(title: "Saved", modelId: "gpt-5")])
        await first.value
        await second.value

        // Then
        XCTAssertEqual(titlesAtReturn, ["Saved"])
    }

    // MARK: - Tests — One chat

    func test_conversationDidUpdate_withID_updatesOnlyThatRow() async {
        // Given
        let start = Date(timeIntervalSince1970: 1_766_188_800)
        let newer = Conversation(title: "Newer", modelId: "gpt-5", updatedAt: start.addingTimeInterval(20))
        var older = Conversation(title: "Older", modelId: "gpt-5", updatedAt: start)
        let oldest = Conversation(title: "Oldest", modelId: "gpt-5", updatedAt: start.addingTimeInterval(-20))
        sut.updateLoadedState(.init(conversations: [newer, older, oldest]))

        // When: the chat in the middle gets a reply.
        older.title = "Answered"
        older.updatedAt = start.addingTimeInterval(30)
        load.stored = [older]
        NotificationCenter.default.postConversationDidUpdate(older.id)
        await waitUntil { self.sut.conversations.first?.title == "Answered" }

        // Then
        XCTAssertEqual(sut.conversations.map(\.title), ["Answered", "Newer", "Oldest"])
        XCTAssertEqual(sut.filteredConversations.map(\.title), ["Answered", "Newer", "Oldest"])
        XCTAssertEqual(load.readIDs, [older.id])
        XCTAssertEqual(load.callCount, 0)
    }

    func test_conversationDidUpdate_withIDOfADeletedChat_removesItsRow() async {
        // Given
        let kept = Conversation(title: "Kept", modelId: "gpt-5")
        let deleted = Conversation(title: "Deleted", modelId: "gpt-5")
        sut.updateLoadedState(.init(conversations: [kept, deleted]))

        // When
        NotificationCenter.default.postConversationDidUpdate(deleted.id)
        await waitUntil { self.sut.conversations.count == 1 }

        // Then
        XCTAssertEqual(sut.conversations.map(\.id), [kept.id])
    }

    func test_conversationDidUpdate_withAndWithoutIDDuringReload_readsEverythingOnce() async {
        // Given
        postUpdate()
        await waitUntil { self.load.pending.count == 1 }

        // When: any poster without an id still reloads the whole history.
        NotificationCenter.default.postConversationDidUpdate(UUID())
        postUpdate()
        NotificationCenter.default.postConversationDidUpdate(UUID())
        await settle()
        load.finishNext(with: [])
        await waitUntil { self.load.pending.count == 1 }
        load.finishNext(with: [])
        await settle()

        // Then
        XCTAssertEqual(load.callCount, 2)
        XCTAssertTrue(load.readIDs.isEmpty)
    }

    // MARK: - Tests — Publishing

    func test_reloadConversations_showsChatsAndFoldersTogether() async {
        // Given
        let chat = Conversation(title: "Filed", modelId: "gpt-5")
        let folder = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        folders.snapshot = .init(folders: [folder], memberships: [
            .init(conversationId: chat.id, folderId: folder.id, updatedAt: .now)
        ])
        let reload = Task { await sut.reloadConversations() }
        await waitUntil { self.load.pending.count == 1 }
        XCTAssertTrue(sut.folders.isEmpty)
        XCTAssertTrue(sut.conversations.isEmpty)

        // When
        load.finishNext(with: [chat])
        await waitUntil { !self.sut.conversations.isEmpty }

        // Then: no moment passes with the chat shown and its folder missing.
        XCTAssertEqual(sut.folders, [folder])
        XCTAssertEqual(sut.folderIDs[chat.id], folder.id)
        XCTAssertEqual(sut.filteredConversations.map(\.id), [chat.id])
        await reload.value
    }

    func test_reloadConversations_failedRead_stillShowsFolders() async {
        // Given
        let folder = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        folders.snapshot = .init(folders: [folder], memberships: [])
        let reload = Task { await sut.reloadConversations() }
        await waitUntil { self.load.pending.count == 1 }

        // When
        load.failNext(with: CocoaError(.fileReadCorruptFile))
        await reload.value

        // Then
        XCTAssertNotNil(sut.errorMessage)
        XCTAssertEqual(sut.folders, [folder])
    }

    func test_reloadConversations_duringASearch_searchesTheChatsItRead() async {
        // Given: a search that found nothing in the chats as they were.
        sut.send(.searchChanged("plan"))
        await sut.searchTask?.value
        XCTAssertTrue(sut.filteredConversations.isEmpty)

        // When
        let reload = Task { await sut.reloadConversations() }
        await waitUntil { self.load.pending.count == 1 }
        load.finishNext(with: [
            Conversation(title: "Launch plan", modelId: "gpt-5"), Conversation(title: "Holiday", modelId: "gpt-5")
        ])
        await reload.value
        await sut.searchTask?.value

        // Then
        XCTAssertEqual(sut.conversations.count, 2)
        XCTAssertEqual(sut.filteredConversations.map(\.title), ["Launch plan"])
    }
}

// MARK: - Private

private extension ConversationListReloadTests {
    func makeViewModel() -> ConversationListViewModel {
        ConversationListViewModel(
            state: .loaded(.init()),
            loadConversationsUseCase: load,
            deleteConversationUseCase: MockDeleteConversationUseCase(),
            pinConversationUseCase: MockPinConversationUseCase(),
            updateConversationTagsUseCase: MockUpdateConversationTagsUseCase(),
            renameConversationUseCase: MockRenameConversationUseCase(),
            fetchModelsUseCase: MockFetchModelsUseCase(),
            syncConversationsUseCase: MockSyncConversationsUseCase(),
            exportBackupUseCase: MockExportBackupUseCase(),
            importConversationsUseCase: MockImportConversationsUseCase(),
            settingsManager: MockSettingsManager(),
            folderRepository: folders,
            searchDelay: .zero,
            cloudRetryDelays: []
        )
    }

    func postUpdate() {
        NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
    }

    func settle() async {
        try? await Task.sleep(for: .milliseconds(50))
    }

    func waitUntil(
        _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        for _ in 0..<1_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("Condition was not satisfied", file: file, line: line)
    }
}

/// Holds each local load until the test ends it.
@MainActor
private final class GatedLoadConversationsUseCase: LoadConversationsUseCaseProtocol {
    private(set) var callCount = 0
    private(set) var pending: [CheckedContinuation<[Conversation], any Error>] = []
    /// What a read of one chat finds, which is not held.
    var stored: [Conversation] = []
    private(set) var readIDs: [UUID] = []

    func execute() async throws -> [Conversation] { try await executeLocally() }

    func executeLocally() async throws -> [Conversation] {
        callCount += 1
        return try await withCheckedThrowingContinuation { pending.append($0) }
    }

    func executeLocally(id: UUID) async throws -> Conversation? {
        readIDs.append(id)
        return stored.first { $0.id == id }
    }

    func executeForBackup() async throws -> ConversationBackupSnapshot { throw CocoaError(.featureUnsupported) }

    func finishNext(with conversations: [Conversation]) {
        pending.removeFirst().resume(returning: conversations)
    }

    func failNext(with error: any Error) {
        pending.removeFirst().resume(throwing: error)
    }

    func finishAll() {
        while !pending.isEmpty { finishNext(with: []) }
    }
}

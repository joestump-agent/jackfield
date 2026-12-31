//
//  ConversationStorageSummaryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Summaries are kept between reads. These tests change the store in every way that could leave a
/// kept one behind.
@MainActor
final class ConversationStorageSummaryTests: XCTestCase {
    private var directory: URL!
    private var storage: ConversationStorage!

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        storage = nil
        directory = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Freshness

    func test_loadSummaries_unchangedStore_decodesNothing() async throws {
        // Given
        try await save("First", "Second", "Third")
        let before = try await storage.loadSummaries()

        // When
        let (after, decodes) = try await countingDecodes { try await self.storage.loadSummaries() }

        // Then
        XCTAssertEqual(after, before)
        XCTAssertEqual(after.count, 3)
        XCTAssertEqual(decodes, 0)
    }

    func test_loadSummaries_fileReplacedByAnotherStore_decodesOnlyThatFile() async throws {
        // Given
        let chats = try await save("First", "Second", "Third")
        _ = try await storage.loadSummaries()
        let other = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        _ = try await other.rename(chats[1].id, title: "Renamed", synchronize: false)

        // When
        let (summaries, decodes) = try await countingDecodes { try await self.storage.loadSummaries() }

        // Then
        XCTAssertEqual(summaries.first { $0.id == chats[1].id }?.title, "Renamed")
        XCTAssertEqual(decodes, 1)
    }

    func test_loadSummaries_sameSizedChange_isSeen() async throws {
        // Given
        let chat = try await save("Alpha")[0]
        _ = try await storage.loadSummaries()
        let url = await storage.conversationFileURL(for: chat.id)
        let stored = try String(contentsOf: url, encoding: .utf8)
        let modifiedAt = try XCTUnwrap(
            url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        )

        // When: the new file has the size and even the date of the old one.
        try stored.replacingOccurrences(of: "Alpha", with: "Bravo")
            .write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)

        // Then
        let summaries = try await storage.loadSummaries()
        XCTAssertEqual(summaries.map(\.title), ["Bravo"])
    }

    func test_loadSummaries_deletedAndRecreatedChat_followsTheStore() async throws {
        // Given
        let chats = try await save("Stays", "Goes")
        _ = try await storage.loadSummaries()

        // When
        try await storage.delete(chats[1].id, synchronize: false)
        let afterDelete = try await storage.loadSummaries()
        var recreated = chats[1]
        recreated.title = "Back"
        recreated.updatedAt = Date().addingTimeInterval(60)
        try await storage.save(recreated)
        let afterRecreation = try await storage.loadSummaries()

        // Then
        XCTAssertEqual(afterDelete.map(\.title), ["Stays"])
        XCTAssertEqual(afterRecreation.map(\.title), ["Back", "Stays"])
    }

    func test_loadSummaries_matchesTheChatsAndOrderOfLoadLocal() async throws {
        // Given: a chat whose tombstone is newer than its file, as after a sync from elsewhere.
        let chats = try await save("First", "Hidden", "Third")
        try await storage.saveTombstones([
            ConversationTombstone(conversationId: chats[1].id, deletedAt: Date().addingTimeInterval(60))
        ])

        // When
        let summaries = try await storage.loadSummaries()
        let conversations = try await storage.loadLocal()

        // Then
        XCTAssertEqual(summaries.map(\.id), conversations.map(\.id))
        XCTAssertEqual(summaries.map(\.title), ["Third", "First"])
    }

    func test_loadSummaries_unreadableChat_throws() async throws {
        // Given
        let chat = try await save("Fine")[0]
        _ = try await storage.loadSummaries()

        // When
        try Data("{".utf8).write(to: await storage.conversationFileURL(for: chat.id), options: .atomic)

        // Then
        do {
            _ = try await storage.loadSummaries()
            XCTFail("An unreadable chat is reported, not left out")
        } catch {}
    }

    // MARK: - Tests — Whole history

    func test_loadLocal_again_decodesOnlyTheChatThatChanged() async throws {
        // Given
        let chats = try await save("First", "Second", "Third")
        let storage = try XCTUnwrap(storage)
        _ = try await storage.loadLocal()
        var changed = chats[1]
        changed.title = "Changed"
        try await storage.save(changed)

        // When
        let (loaded, decodes) = try await countingDecodes { try await storage.loadLocal() }

        // Then
        XCTAssertEqual(loaded.first { $0.id == changed.id }?.title, "Changed")
        XCTAssertEqual(loaded.count, 3)
        XCTAssertEqual(decodes, 1)
    }

    // MARK: - Tests — One chat

    func test_loadLocalByID_decodesOneChat() async throws {
        // Given: a store no one has read yet.
        let chats = try await save("First", "Second", "Third")
        let repository = makeRepository()

        // When
        let (chat, decodes) = try await countingDecodes { try await repository.loadLocal(id: chats[1].id) }

        // Then
        XCTAssertEqual(chat?.title, "Second")
        XCTAssertEqual(decodes, 1)
    }

    func test_loadLocalByID_deletedOrUnknownChat_returnsNil() async throws {
        // Given: one chat deleted here, and one whose newer tombstone came from another device.
        let chats = try await save("Deleted", "Hidden")
        try await storage.delete(chats[0].id, synchronize: false)
        try await storage.saveTombstones([
            ConversationTombstone(conversationId: chats[1].id, deletedAt: Date().addingTimeInterval(60))
        ])
        let repository = makeRepository()

        // When
        let deleted = try await repository.loadLocal(id: chats[0].id)
        let hidden = try await repository.loadLocal(id: chats[1].id)
        let unknown = try await repository.loadLocal(id: UUID())

        // Then
        XCTAssertNil(deleted)
        XCTAssertNil(hidden)
        XCTAssertNil(unknown)
    }

    func test_loadLocalByID_kagentChatThatArrivedLate_isMigrated() async throws {
        // Given: the history was read, and iCloud then brings a chat from an older version.
        try await save("Current")
        let repository = makeRepository()
        _ = try await repository.loadLocal()
        let legacy = Conversation(title: "Legacy", modelId: "kagent:default/reviewer")
        try await storage.save(legacy)

        // When
        let chat = try await repository.loadLocal(id: legacy.id)
        let all = try await repository.loadLocal()

        // Then
        XCTAssertEqual(chat?.modelId, "a2a:default/reviewer")
        XCTAssertEqual(all.first { $0.id == legacy.id }, chat)
    }

    // MARK: - Tests — Preview

    func test_init_longMessage_cutsThePreview() {
        let message = ChatMessage(role: .assistant, content: "\n  " + String(repeating: "word ", count: 10_000))

        let summary = ConversationOverview(Conversation(modelId: "gpt-5", messages: [message]))

        XCTAssertTrue(summary.preview.hasPrefix("word word"))
        XCTAssertLessThanOrEqual(summary.preview.count, ConversationOverview.previewLength)
        XCTAssertGreaterThan(summary.preview.count, ConversationOverview.previewLength - 10)
    }
}

// MARK: - Private

private extension ConversationStorageSummaryTests {
    /// Stores one chat per title, each changed later than the one before.
    @discardableResult
    func save(_ titles: String...) async throws -> [Conversation] {
        var chats: [Conversation] = []
        for (index, title) in titles.enumerated() {
            let chat = Conversation(
                title: title, modelId: "gpt-5",
                updatedAt: Date(timeIntervalSince1970: 1_766_188_800 + TimeInterval(index))
            )
            try await storage.save(chat)
            chats.append(chat)
        }
        return chats
    }

    func makeRepository() -> ConversationRepository {
        ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
    }

    func countingDecodes<Value>(_ work: () async throws -> Value) async throws -> (Value, Int) {
        let recorder = WorkCounter.Recorder()
        let value = try await WorkCounter.$recorder.withValue(recorder) { try await work() }
        return (value, recorder.count(of: .conversationDecode))
    }
}

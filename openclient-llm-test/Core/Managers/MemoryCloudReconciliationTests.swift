//
//  MemoryCloudReconciliationTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class MemoryCloudReconciliationTests: XCTestCase {
    // MARK: - Tests

    func test_synchronize_memoryCloudOnly_downloadsRemoteEntriesIntoLocal() async throws {
        try await withHarness { harness in
            // Given
            let id = UUID()
            harness.api.memoryListResponses = [
                LiteLLMMemoryListResponse(
                    memories: [makeRemoteEntry(id: id, content: "From remote", updatedAt: revision(2_000))],
                    total: 1
                )
            ]

            // When
            try await harness.manager.synchronize()

            // Then
            let items = harness.manager.getItems()
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?.id, id)
            XCTAssertEqual(items.first?.content, "From remote")
        }
    }

    func test_synchronize_remoteNewer_winsOverLocal() async throws {
        try await withHarness { harness in
            // Given
            let id = UUID()
            let localItem = makeLocalItem(id: id, content: "Local older", updatedAt: revision(1_000))
            try await harness.manager.add(localItem)
            harness.api.memoryListResponses = [
                LiteLLMMemoryListResponse(
                    memories: [makeRemoteEntry(id: id, content: "Remote newer", updatedAt: revision(2_000))],
                    total: 1
                )
            ]

            // When
            try await harness.manager.synchronize()

            // Then
            let items = harness.manager.getItems()
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?.content, "Remote newer")
        }
    }

    func test_synchronize_localNewer_winsAndPushesToRemote() async throws {
        try await withHarness { harness in
            // Given
            let id = UUID()
            let localItem = makeLocalItem(id: id, content: "Local newer", updatedAt: revision(2_000))
            try await harness.manager.add(localItem)
            harness.api.memoryListResponses = [
                LiteLLMMemoryListResponse(
                    memories: [makeRemoteEntry(id: id, content: "Remote older", updatedAt: revision(1_000))],
                    total: 1
                )
            ]
            harness.api.memoryUpsertResult = makeRemoteEntry(id: id, content: "Local newer", updatedAt: revision(2_000))

            // When
            try await harness.manager.synchronize()

            // Then
            let items = harness.manager.getItems()
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?.content, "Local newer")
            XCTAssertEqual(harness.api.memoryUpsertCallCount, 1)
            XCTAssertEqual(harness.api.lastMemoryUpsertKey, "openclient:home:\(id.uuidString)")
        }
    }

    func test_synchronize_localOnlyItem_isPushedToRemote() async throws {
        try await withHarness { harness in
            // Given
            let id = UUID()
            let localItem = makeLocalItem(id: id, content: "Only local", updatedAt: revision(1_000))
            try await harness.manager.add(localItem)
            harness.api.memoryListResponses = [LiteLLMMemoryListResponse(memories: [], total: 0)]

            // When
            try await harness.manager.synchronize()

            // Then
            XCTAssertEqual(harness.api.memoryUpsertCallCount, 1)
            XCTAssertEqual(harness.api.lastMemoryUpsertKey, "openclient:home:\(id.uuidString)")
        }
    }

    func test_synchronize_mergesWithoutDuplicates() async throws {
        try await withHarness { harness in
            // Given
            let sharedID = UUID()
            let localOnly = UUID()
            try await harness.manager.add(makeLocalItem(id: sharedID, content: "Local", updatedAt: revision(1_000)))
            try await harness.manager.add(
                makeLocalItem(id: localOnly, content: "Local only", updatedAt: revision(1_000))
            )
            harness.api.memoryListResponses = [
                LiteLLMMemoryListResponse(
                    memories: [makeRemoteEntry(id: sharedID, content: "Remote", updatedAt: revision(2_000))],
                    total: 1
                )
            ]

            // When
            try await harness.manager.synchronize()

            // Then
            let items = harness.manager.getItems()
            XCTAssertEqual(items.count, 2)
            XCTAssertEqual(Set(items.map(\.id)), Set([sharedID, localOnly]))
        }
    }

    func test_add_pushesItemToRemoteNamespace() async throws {
        try await withHarness { harness in
            // Given
            let item = makeLocalItem(content: "Saved by tool", updatedAt: revision(1_000))

            // When
            try await harness.manager.add(item)

            // Then
            XCTAssertEqual(harness.api.memoryCreateCallCount, 1)
            XCTAssertEqual(harness.api.lastMemoryCreatePayload?.key, "openclient:home:\(item.id.uuidString)")
        }
    }

    func test_delete_removesItemFromRemoteNamespace() async throws {
        try await withHarness { harness in
            // Given
            let item = makeLocalItem(content: "Doomed", updatedAt: revision(1_000))
            try await harness.manager.add(item)

            // When
            try await harness.manager.delete(id: item.id)

            // Then
            XCTAssertEqual(harness.api.memoryDeleteCallCount, 1)
            XCTAssertEqual(harness.api.lastMemoryDeleteKey, "openclient:home:\(item.id.uuidString)")
            XCTAssertTrue(harness.manager.getItems().isEmpty)
        }
    }

    func test_delete_writesTombstoneCarryingTheDeleteTime() async throws {
        try await withHarness { harness in
            // Given
            let item = makeLocalItem(content: "Shared delete", updatedAt: revision(1_000))
            try await harness.manager.add(item)

            // When
            try await harness.manager.delete(id: item.id)

            // Then
            XCTAssertEqual(harness.api.memoryUpsertKeys, ["openclient:home:deleted:\(item.id.uuidString)"])
            let value = try XCTUnwrap(harness.api.lastMemoryUpsertPayload).value
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            XCTAssertNotNil(formatter.date(from: value))
        }
    }

    func test_synchronize_tombstoneRemovesLocalItemOnAnotherDevice() async throws {
        try await withHarness { harness in
            // Given
            let id = UUID()
            try await harness.manager.add(makeLocalItem(id: id, content: "Shared", updatedAt: revision(1_000)))
            harness.api.memoryListResponses = [
                LiteLLMMemoryListResponse(
                    memories: [makeTombstoneEntry(id: id, deletedAt: revision(2_000))],
                    total: 1
                )
            ]

            // When
            try await harness.manager.synchronize()

            // Then
            XCTAssertTrue(harness.manager.getItems().isEmpty)
        }
    }

    func test_synchronize_recreatedItemNewerThanTombstoneSurvives() async throws {
        try await withHarness { harness in
            // Given
            let id = UUID()
            try await harness.manager.add(makeLocalItem(id: id, content: "Original", updatedAt: revision(1_000)))
            try await harness.manager.delete(id: id)
            try await harness.manager.add(
                makeLocalItem(id: id, content: "Recreated", updatedAt: revision(3_000))
            )
            harness.api.memoryListResponses = [
                LiteLLMMemoryListResponse(
                    memories: [makeTombstoneEntry(id: id, deletedAt: revision(2_000))],
                    total: 1
                )
            ]

            // When
            try await harness.manager.synchronize()

            // Then
            let items = harness.manager.getItems()
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?.content, "Recreated")
        }
    }

    func test_deleteAll_writesTombstonesForEveryLocalItem() async throws {
        try await withHarness { harness in
            // Given
            let first = makeLocalItem(content: "First", updatedAt: revision(1_000))
            let second = makeLocalItem(content: "Second", updatedAt: revision(1_500))
            try await harness.manager.add(first)
            try await harness.manager.add(second)

            // When
            try await harness.manager.deleteAll()

            // Then
            XCTAssertEqual(harness.api.memoryUpsertKeys.sorted(), [
                "openclient:home:deleted:\(first.id.uuidString)",
                "openclient:home:deleted:\(second.id.uuidString)",
            ].sorted())
            XCTAssertTrue(harness.manager.getItems().isEmpty)
        }
    }

    // MARK: - Private

    private func withHarness<Result>(
        _ operation: @MainActor (MemoryCloudHarness) async throws -> Result
    ) async throws -> Result {
        let documentsURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: documentsURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: documentsURL) }
        let suiteName = "MemoryCloudReconciliationTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { throw CocoaError(.fileWriteUnknown) }
        defaults.removePersistentDomain(forName: suiteName)
        let settings = MockSettingsManager()
        settings.isCloudSyncEnabled = false
        settings.memoryCloudSyncEnabled = true
        settings.memoryCloudNamespace = "home"
        let api = MockAPIClient()
        api.memoryCreateResult = LiteLLMMemoryEntry(
            memoryId: nil,
            key: "openclient:default:00000000-0000-0000-0000-000000000000",
            value: "",
            metadata: nil,
            userId: nil, teamId: nil, createdAt: nil, createdBy: nil, updatedAt: nil, updatedBy: nil
        )
        api.memoryUpsertResult = LiteLLMMemoryEntry(
            memoryId: nil,
            key: "openclient:default:00000000-0000-0000-0000-000000000000",
            value: "",
            metadata: nil,
            userId: nil, teamId: nil, createdAt: nil, createdBy: nil, updatedAt: nil, updatedBy: nil
        )
        api.memoryDeleteResult = LiteLLMMemoryDeleteResponse(
            key: "openclient:home:00000000-0000-0000-0000-000000000000",
            deleted: true
        )
        let memoryCloud = MemoryCloudSyncManager(settingsManager: settings, client: api)
        let manager = MemoryManager(
            settingsManager: settings,
            cloudSyncManager: MockCloudSyncManager(),
            memoryCloudSyncManager: memoryCloud,
            documentsURL: documentsURL,
            userDefaults: defaults
        )
        let harness = MemoryCloudHarness(documentsURL: documentsURL, settings: settings, api: api, manager: manager)
        return try await operation(harness)
    }

    private func makeLocalItem(id: UUID = UUID(), content: String, updatedAt: Date) -> MemoryItem {
        MemoryItem(id: id, content: content, createdAt: revision(500), updatedAt: updatedAt)
    }

    private func makeRemoteEntry(id: UUID, content: String, updatedAt: Date) -> LiteLLMMemoryEntry {
        LiteLLMMemoryEntry(
            memoryId: nil,
            key: "openclient:home:\(id.uuidString)",
            value: content,
            metadata: MemoryCloudMetadata(
                isEnabled: true, source: .user, createdAt: revision(500), updatedAt: updatedAt
            ),
            userId: nil, teamId: nil, createdAt: nil, createdBy: nil, updatedAt: nil, updatedBy: nil
        )
    }

    private func makeTombstoneEntry(id: UUID, deletedAt: Date) -> LiteLLMMemoryEntry {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return LiteLLMMemoryEntry(
            memoryId: nil,
            key: "openclient:home:deleted:\(id.uuidString)",
            value: formatter.string(from: deletedAt),
            metadata: nil,
            userId: nil, teamId: nil, createdAt: nil, createdBy: nil, updatedAt: nil, updatedBy: nil
        )
    }

    private func revision(_ value: TimeInterval) -> Date {
        Date(timeIntervalSince1970: value)
    }
}

private struct MemoryCloudHarness {
    let documentsURL: URL
    let settings: MockSettingsManager
    let api: MockAPIClient
    let manager: MemoryManager
}

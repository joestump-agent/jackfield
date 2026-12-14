//
//  MemoryCloudSyncManagerTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class MemoryCloudSyncManagerTests: XCTestCase {
    // MARK: - Key scheme

    func test_keyPrefix_withNamespace_usesOpenclientScheme() {
        let sut = makeSUT()
        XCTAssertEqual(sut.keyPrefix(namespace: "home"), "openclient:home:")
    }

    func test_keyPrefix_emptyNamespace_fallsBackToStableDefault() {
        let sut = makeSUT()
        XCTAssertEqual(sut.keyPrefix(namespace: ""), "openclient:default:")
    }

    func test_keyPrefix_whitespaceNamespace_fallsBackToStableDefault() {
        let sut = makeSUT()
        XCTAssertEqual(sut.keyPrefix(namespace: "   "), "openclient:default:")
    }

    // MARK: - Push / upsert / delete deltas

    func test_pushItem_createsEntryWithNamespacedKey() async throws {
        let api = MockAPIClient()
        let item = makeItem(content: "Prefers dark mode")
        api.memoryCreateResult = makeEntry(key: "openclient:home:\(item.id.uuidString)", value: item.content)
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        try await sut.pushItem(item, namespace: "home")

        XCTAssertEqual(api.memoryCreateCallCount, 1)
        XCTAssertEqual(api.lastMemoryCreatePayload?.key, "openclient:home:\(item.id.uuidString)")
        XCTAssertEqual(api.lastMemoryCreatePayload?.value, "Prefers dark mode")
    }

    func test_pushItem_conflict_fallsBackToUpsert() async throws {
        let api = MockAPIClient()
        let item = makeItem(content: "Conflicting")
        api.memoryCreateError = APIError.httpError(statusCode: 409)
        api.memoryUpsertResult = makeEntry(key: "openclient:home:\(item.id.uuidString)", value: item.content)
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        try await sut.pushItem(item, namespace: "home")

        XCTAssertEqual(api.memoryCreateCallCount, 1)
        XCTAssertEqual(api.memoryUpsertCallCount, 1)
        XCTAssertEqual(api.lastMemoryUpsertKey, "openclient:home:\(item.id.uuidString)")
    }

    func test_pushItem_orphanRow_surfacesActionableError() async throws {
        let api = MockAPIClient()
        let item = makeItem(content: "Orphaned")
        api.memoryCreateError = APIError.httpError(statusCode: 400)
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        await assertAsyncThrows(
            errorPrefix: "This LiteLLM key has no user or team bound",
            operation: { try await sut.pushItem(item, namespace: "home") }
        )
    }

    func test_probeAvailability_refusedKey_throwsAccessError() async {
        for error in [APIError.unauthorized, .httpError(statusCode: 403)] {
            let api = MockAPIClient()
            api.requestError = error
            let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

            do {
                _ = try await sut.probeAvailability()
                XCTFail("Expected an error for \(error)")
            } catch {
                XCTAssertEqual(error as? MemoryCloudAccessError, MemoryCloudAccessError())
            }
        }
    }

    func test_upsertItem_usesNamespacedKey() async throws {
        let api = MockAPIClient()
        let item = makeItem(content: "Updated")
        api.memoryUpsertResult = makeEntry(key: "openclient:work:\(item.id.uuidString)", value: item.content)
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        try await sut.upsertItem(item, namespace: "work")

        XCTAssertEqual(api.memoryUpsertCallCount, 1)
        XCTAssertEqual(api.lastMemoryUpsertKey, "openclient:work:\(item.id.uuidString)")
    }

    func test_deleteItem_treatsNotFoundAsAlreadyDeleted() async throws {
        let api = MockAPIClient()
        let item = makeItem(content: "Doomed")
        api.memoryDeleteError = APIError.httpError(statusCode: 404)
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        try await sut.deleteItem(id: item.id, namespace: "home")

        XCTAssertEqual(api.memoryDeleteCallCount, 1)
        XCTAssertEqual(api.lastMemoryDeleteKey, "openclient:home:\(item.id.uuidString)")
    }

    // MARK: - Availability probe

    func test_probeAvailability_success_returnsTrue() async throws {
        let api = MockAPIClient()
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        let available = try await sut.probeAvailability()

        XCTAssertTrue(available)
    }

    func test_probeAvailability_notFound_returnsFalse() async throws {
        let api = MockAPIClient()
        api.requestError = APIError.httpError(statusCode: 404)
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        let available = try await sut.probeAvailability()

        XCTAssertFalse(available)
    }

    // MARK: - Pagination

    func test_fetchAllEntries_singlePage_collectsAll() async throws {
        let api = MockAPIClient()
        let entries = (0..<3).map { makeEntry(key: "openclient:home:\(UUID().uuidString)", value: "entry-\($0)") }
        api.memoryListResponses = [LiteLLMMemoryListResponse(memories: entries, total: entries.count)]
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        let collected = try await sut.fetchAllEntries(namespace: "home")

        XCTAssertEqual(collected.count, 3)
        XCTAssertEqual(api.memoryListCallCount, 1)
        XCTAssertEqual(api.lastMemoryKeyPrefix, "openclient:home:")
    }

    func test_fetchAllEntries_paginatesUntilTotalReached() async throws {
        let api = MockAPIClient()
        let firstPage = (0..<500).map { makeEntry(key: "openclient:home:\(UUID().uuidString)", value: "page1-\($0)") }
        let secondPage = (0..<100).map { makeEntry(key: "openclient:home:\(UUID().uuidString)", value: "page2-\($0)") }
        api.memoryListResponses = [
            LiteLLMMemoryListResponse(memories: firstPage, total: 600),
            LiteLLMMemoryListResponse(memories: secondPage, total: 600),
        ]
        let sut = MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: api)

        let collected = try await sut.fetchAllEntries(namespace: "home")

        XCTAssertEqual(collected.count, 600)
        XCTAssertEqual(api.memoryListCallCount, 2)
    }

    // MARK: - Metadata encoding

    func test_metadata_encodesSchemaEnabledSourceAndDates() throws {
        let sut = makeSUT()
        let createdAt = Date(timeIntervalSince1970: 1_000)
        let updatedAt = Date(timeIntervalSince1970: 2_000)
        let item = MemoryItem(
            content: "Encoded", isEnabled: false, createdAt: createdAt, source: .model, updatedAt: updatedAt
        )

        let metadata = sut.metadata(for: item)
        let data = try JSONEncoder().encode(metadata)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]

        XCTAssertEqual(json?["schema"] as? Int, 1)
        XCTAssertEqual(json?["enabled"] as? Bool, false)
        XCTAssertEqual(json?["source"] as? String, "model")
        XCTAssertNotNil(json?["createdAt"] as? String)
        XCTAssertNotNil(json?["updatedAt"] as? String)
    }

    func test_metadata_roundTripsThroughCoding() throws {
        let sut = makeSUT()
        let item = makeItem(content: "Round trip", isEnabled: true)
        let metadata = sut.metadata(for: item)

        let data = try JSONEncoder().encode(metadata)
        let decoded = try JSONDecoder().decode(MemoryCloudMetadata.self, from: data)

        // ISO8601 timestamps carry millisecond precision, so compare dates at that granularity.
        XCTAssertEqual(decoded.schema, metadata.schema)
        XCTAssertEqual(decoded.isEnabled, metadata.isEnabled)
        XCTAssertEqual(decoded.source, metadata.source)
        let createdAt = try XCTUnwrap(decoded.createdAt)
        XCTAssertEqual(createdAt.timeIntervalSince1970, item.createdAt.timeIntervalSince1970, accuracy: 0.001)
        let updatedAt = try XCTUnwrap(decoded.updatedAt)
        XCTAssertEqual(updatedAt.timeIntervalSince1970, item.updatedAt.timeIntervalSince1970, accuracy: 0.001)
    }

    // MARK: - Entry mapping

    func test_memoryItem_mapsEntryFieldsUsingKeySuffixAsID() throws {
        let sut = makeSUT()
        let id = UUID()
        let createdAt = Date(timeIntervalSince1970: 1_000)
        let updatedAt = Date(timeIntervalSince1970: 2_000)
        let entry = LiteLLMMemoryEntry(
            memoryId: "litellm-uuid",
            key: "openclient:home:\(id.uuidString)",
            value: "Mapped content",
            metadata: MemoryCloudMetadata(
                isEnabled: false, source: .model, createdAt: createdAt, updatedAt: updatedAt
            ),
            userId: nil, teamId: nil, createdAt: nil, createdBy: nil, updatedAt: nil, updatedBy: nil
        )

        let mapped = try XCTUnwrap(sut.memoryItem(for: entry, keyPrefix: "openclient:home:"))

        XCTAssertEqual(mapped.id, id)
        XCTAssertEqual(mapped.content, "Mapped content")
        XCTAssertEqual(mapped.isEnabled, false)
        XCTAssertEqual(mapped.source, .model)
        XCTAssertEqual(mapped.createdAt, createdAt)
        XCTAssertEqual(mapped.updatedAt, updatedAt)
    }

    func test_memoryItem_withoutMetadata_usesSensibleDefaults() throws {
        let sut = makeSUT()
        let id = UUID()
        let entry = LiteLLMMemoryEntry(
            memoryId: nil,
            key: "openclient:home:\(id.uuidString)",
            value: "No metadata",
            metadata: nil,
            userId: nil, teamId: nil, createdAt: nil, createdBy: nil, updatedAt: nil, updatedBy: nil
        )

        let mapped = try XCTUnwrap(sut.memoryItem(for: entry, keyPrefix: "openclient:home:"))

        XCTAssertEqual(mapped.id, id)
        XCTAssertTrue(mapped.isEnabled)
        XCTAssertEqual(mapped.source, .user)
    }

    func test_memoryItem_keyOutsidePrefix_returnsNil() throws {
        let sut = makeSUT()
        let entry = LiteLLMMemoryEntry(
            memoryId: nil,
            key: "other:namespace:\(UUID().uuidString)",
            value: "Elsewhere",
            metadata: nil,
            userId: nil, teamId: nil, createdAt: nil, createdBy: nil, updatedAt: nil, updatedBy: nil
        )

        XCTAssertNil(sut.memoryItem(for: entry, keyPrefix: "openclient:home:"))
    }

    // MARK: - Private

    private func makeSUT(file: StaticString = #filePath, line: UInt = #line) -> MemoryCloudSyncManager {
        MemoryCloudSyncManager(settingsManager: MockSettingsManager(), client: MockAPIClient())
    }

    private func makeItem(content: String, isEnabled: Bool = true) -> MemoryItem {
        MemoryItem(content: content, isEnabled: isEnabled, source: .user)
    }

    private func makeEntry(key: String, value: String) -> LiteLLMMemoryEntry {
        LiteLLMMemoryEntry(
            memoryId: nil,
            key: key,
            value: value,
            metadata: nil,
            userId: nil, teamId: nil, createdAt: nil, createdBy: nil, updatedAt: nil, updatedBy: nil
        )
    }

    private func assertAsyncThrows(
        errorPrefix: String,
        operation: @Sendable () async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            try await operation()
            XCTFail("Expected an error", file: file, line: line)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            XCTAssertTrue(
                message.hasPrefix(errorPrefix),
                "Expected error to start with '\(errorPrefix)' but got '\(message)'",
                file: file,
                line: line
            )
        }
    }
}

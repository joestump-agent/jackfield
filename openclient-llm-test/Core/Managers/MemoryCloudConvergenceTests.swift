//
//  MemoryCloudConvergenceTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Runs whole devices against one in-memory LiteLLM server through the real `APIClient`, so these
/// cover what other devices observe rather than which calls a single device made.
@MainActor
final class MemoryCloudConvergenceTests: XCTestCase {
    // MARK: - Properties

    private let host = "memory-\(UUID().uuidString.lowercased()).test"
    private var documentsURLs: [URL] = []

    // MARK: - Lifecycle

    override func tearDown() async throws {
        documentsURLs.forEach { try? FileManager.default.removeItem(at: $0) }
        try await super.tearDown()
    }

    // MARK: - Edits

    func test_edit_reachesDeviceHoldingThePreviousRevision() async throws {
        // Given
        let (deviceA, deviceB) = (try makeDevice(), try makeDevice())
        let item = MemoryItem(content: "Z original", createdAt: Date(timeIntervalSince1970: 1_000))
        try await deviceA.manager.add(item)
        try await deviceB.manager.synchronize()

        // When
        var edited = try XCTUnwrap(deviceA.manager.getItems().first)
        edited.content = "A edited"
        try await deviceA.manager.update(edited)
        try await deviceB.manager.synchronize()

        // Then
        XCTAssertEqual(deviceB.manager.getItems().map(\.content), ["A edited"])
        XCTAssertEqual(server { $0.rows[self.key(item.id)]?.value }, "A edited")
    }

    func test_update_unknownItem_isNotPushed() async throws {
        let device = try makeDevice()

        try await device.manager.update(MemoryItem(content: "Never stored"))

        XCTAssertTrue(server { $0.rows.isEmpty })
    }

    // MARK: - Deletes

    func test_deleteWhileSyncIsOff_convergesOnceSyncResumes() async throws {
        // Given
        let (deviceA, deviceB) = (try makeDevice(), try makeDevice())
        let item = MemoryItem(content: "Shared", createdAt: Date(timeIntervalSince1970: 1_000))
        try await deviceA.manager.add(item)
        try await deviceB.manager.synchronize()

        // When
        deviceA.settings.memoryCloudSyncEnabled = false
        try await deviceA.manager.delete(id: item.id)
        deviceA.settings.memoryCloudSyncEnabled = true
        try await deviceA.manager.synchronize()
        try await deviceB.manager.synchronize()

        // Then
        XCTAssertTrue(deviceB.manager.getItems().isEmpty)
        XCTAssertNil(server { $0.rows[self.key(item.id)] })
    }

    func test_deleteRightAfterEdits_convergesOnOtherDevice() async throws {
        // Given: consecutive edits advance `updatedAt` past the wall clock.
        let (deviceA, deviceB) = (try makeDevice(), try makeDevice())
        let item = MemoryItem(content: "Shared", createdAt: Date(timeIntervalSince1970: 1_000))
        try await deviceA.manager.add(item)
        for content in ["One", "Two", "Three"] {
            var edited = try XCTUnwrap(deviceA.manager.getItems().first)
            edited.content = content
            try await deviceA.manager.update(edited)
        }
        try await deviceA.manager.synchronize()
        try await deviceB.manager.synchronize()
        XCTAssertEqual(deviceB.manager.getItems().map(\.content), ["Three"])

        // When
        try await deviceA.manager.delete(id: item.id)
        try await deviceB.manager.synchronize()

        // Then
        XCTAssertTrue(deviceB.manager.getItems().isEmpty)
    }

    func test_deleteAll_removesLiveEntriesFromServer() async throws {
        let device = try makeDevice()
        let item = MemoryItem(content: "Private")
        try await device.manager.add(item)

        try await device.manager.deleteAll()

        XCTAssertNil(server { $0.rows[self.key(item.id)] })
        XCTAssertNotNil(server { $0.rows[self.key(item.id, isTombstone: true)] })
    }

    // MARK: - Foreign and shared rows

    func test_probe_toleratesRowsWrittenByOtherClients() async throws {
        let device = try makeDevice()
        seed(key: "agent:notes", value: "x", metadata: #"{"tags":["a"]}"#)
        seed(key: "agent:scalar", value: "x", metadata: #""hello""#)

        let isAvailable = try await device.cloud.probeAvailability()

        XCTAssertTrue(isAvailable)
    }

    func test_synchronize_sidecarWithoutTimestamps_keepsEnabledFlag() async throws {
        let device = try makeDevice()
        let id = UUID()
        seed(key: key(id), value: "By hand", metadata: #"{"schema":1,"enabled":false,"source":"user"}"#)

        try await device.manager.synchronize()

        let item = try XCTUnwrap(device.manager.getItems().first)
        XCTAssertEqual(item.content, "By hand")
        XCTAssertFalse(item.isEnabled)
    }

    func test_synchronize_whenConverged_writesNothing() async throws {
        let device = try makeDevice()
        try await device.manager.add(MemoryItem(content: "Kept"))
        let deleted = MemoryItem(content: "Deleted")
        try await device.manager.add(deleted)
        try await device.manager.delete(id: deleted.id)
        try await device.manager.synchronize()
        let writes = server { $0.writeCount }

        try await device.manager.synchronize()

        XCTAssertEqual(server { $0.writeCount }, writes)
    }

    func test_synchronize_readOnlyTeamRow_doesNotBlockOwnItems() async throws {
        // Given: LiteLLM lets team members read, but not write, a teammate's row.
        let device = try makeDevice()
        let teammateID = UUID()
        seed(
            key: key(teammateID), value: "Teammate",
            metadata: #"{"schema":1,"createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}"#
        )
        server { $0.readOnlyKeys = [self.key(teammateID)] }
        device.settings.memoryCloudSyncEnabled = false
        let own = MemoryItem(content: "Own")
        try await device.manager.add(own)
        device.settings.memoryCloudSyncEnabled = true

        // When
        try await device.manager.synchronize()

        // Then
        XCTAssertEqual(Set(device.manager.getItems().map(\.content)), ["Teammate", "Own"])
        XCTAssertEqual(server { $0.rows[self.key(own.id)]?.value }, "Own")
    }

    // MARK: - Failures

    func test_add_whenServerFails_keepsLocalItemAndPushesOnNextSync() async throws {
        // Given
        let device = try makeDevice()
        let item = MemoryItem(content: "Offline")
        server { $0.writeStatusCode = 500 }

        // When: a thrown error here makes the save-memory tool retry and store a duplicate.
        try await device.manager.add(item)

        // Then
        XCTAssertEqual(device.manager.getItems().map(\.content), ["Offline"])
        server { $0.writeStatusCode = nil }
        try await device.manager.synchronize()
        XCTAssertEqual(server { $0.rows[self.key(item.id)]?.value }, "Offline")
    }

    func test_writeErrors_distinguishUnboundKeyFromForeignRow() async throws {
        let device = try makeDevice()
        for (status, expected) in [(400, "no user or team bound"), (403, "not allowed to change")] {
            server { $0.writeStatusCode = status }
            do {
                try await device.cloud.upsertItem(MemoryItem(content: "x"), namespace: "home")
                XCTFail("Expected HTTP \(status) to throw")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription)
            }
        }
    }

    // MARK: - Private

    private struct Device {
        let settings: MockSettingsManager
        let cloud: MemoryCloudSyncManager
        let manager: MemoryManager
    }

    private func makeDevice() throws -> Device {
        let documentsURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: documentsURL, withIntermediateDirectories: true)
        documentsURLs.append(documentsURL)
        let settings = MockSettingsManager()
        settings.isCloudSyncEnabled = false
        settings.memoryCloudSyncEnabled = true
        settings.memoryCloudNamespace = "home"
        let client = APIClient(
            session: MockLiteLLMMemoryURLProtocol.makeSession(), serverBaseURL: "https://\(host)", apiKey: "sk-test"
        )
        let cloud = MemoryCloudSyncManager(settingsManager: settings, client: client)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MemoryCloudConvergenceTests.\(UUID().uuidString)"))
        let manager = MemoryManager(
            settingsManager: settings,
            cloudSyncManager: MockCloudSyncManager(),
            memoryCloudSyncManager: cloud,
            documentsURL: documentsURL,
            userDefaults: defaults
        )
        return Device(settings: settings, cloud: cloud, manager: manager)
    }

    @discardableResult
    private func server<Value>(_ body: (inout MockLiteLLMMemoryServer) -> Value) -> Value {
        MockLiteLLMMemoryURLProtocol.withServer(host: host, body)
    }

    private func seed(key: String, value: String, metadata: String) {
        server { $0.rows[key] = .init(value: value, metadata: Data(metadata.utf8)) }
    }

    private func key(_ id: UUID, isTombstone: Bool = false) -> String {
        "openclient:home:\(isTombstone ? "deleted:" : "")\(id.uuidString)"
    }
}

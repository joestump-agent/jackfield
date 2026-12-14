//
//  MemoryCloudTeamTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Several LiteLLM users in one team share a namespace through the real `APIClient`.
@MainActor
final class MemoryCloudTeamTests: XCTestCase {
    // MARK: - Properties

    private let host = "team-\(UUID().uuidString.lowercased()).test"
    private var documentsURLs: [URL] = []

    // MARK: - Lifecycle

    override func tearDown() async throws {
        documentsURLs.forEach { try? FileManager.default.removeItem(at: $0) }
        try await super.tearDown()
    }

    // MARK: - Ownership

    func test_synchronize_teammatesMemory_isLockedOnTheDevice() async throws {
        // Given
        server { $0.exposesUser = true }
        let (ann, ben) = (try makeDevice(user: "ann"), try makeDevice(user: "ben"))
        let item = MemoryItem(content: "Ann's fact")
        try await ann.manager.add(item)

        // When
        try await ben.manager.synchronizeMemoryCloud()

        // Then
        XCTAssertEqual(ben.manager.getMemoryCloudStatuses(), [item.id: .teammate])
        XCTAssertEqual(ann.manager.getMemoryCloudStatuses(), [:])
        var edited = try XCTUnwrap(ben.manager.getItems().first)
        edited.content = "Ben's edit"
        await assertLocked { try await ben.manager.update(edited) }
        await assertLocked { try await ben.manager.delete(id: item.id) }
        try await ben.manager.deleteAll()
        XCTAssertEqual(ben.manager.getItems().map(\.content), ["Ann's fact"])
        XCTAssertEqual(server { $0.rows[self.key(item.id)]?.value }, "Ann's fact")
    }

    func test_synchronize_tombstoneFromTeammate_doesNotDeleteTheOwnersMemory() async throws {
        // Given: LiteLLM lets any user store a tombstone, because its key is a new row.
        let (ann, ben) = (try makeDevice(user: "ann"), try makeDevice(user: "ben"))
        let item = MemoryItem(content: "Ann's fact")
        try await ann.manager.add(item)
        try await ben.cloud.writeTombstone(
            id: item.id, deletedAt: Date().addingTimeInterval(60), namespace: "home"
        )

        // When
        try await ann.manager.synchronizeMemoryCloud()

        // Then
        XCTAssertEqual(ann.manager.getItems().map(\.content), ["Ann's fact"])
        XCTAssertNotNil(server { $0.rows[self.key(item.id)] })
    }

    func test_ownerDeletes_memoryLeavesTheTeammatesDevice() async throws {
        server { $0.exposesUser = true }
        let (ann, ben) = (try makeDevice(user: "ann"), try makeDevice(user: "ben"))
        let item = MemoryItem(content: "Ann's fact")
        try await ann.manager.add(item)
        try await ben.manager.synchronizeMemoryCloud()

        try await ann.manager.delete(id: item.id)
        try await ben.manager.synchronizeMemoryCloud()

        XCTAssertTrue(ben.manager.getItems().isEmpty)
        XCTAssertTrue(ben.manager.getMemoryCloudStatuses().isEmpty)
    }

    func test_teammatesMemoryLeavesTheServer_isNotPublishedAsOwn() async throws {
        // Given
        server { $0.exposesUser = true }
        let (ann, ben) = (try makeDevice(user: "ann"), try makeDevice(user: "ben"))
        let item = MemoryItem(content: "Ann's fact")
        try await ann.manager.add(item)
        try await ben.manager.synchronizeMemoryCloud()

        // When: the row disappears without a tombstone, as when Ben leaves the team.
        server { $0.rows = [:] }
        try await ben.manager.synchronizeMemoryCloud()
        try await ben.manager.synchronizeMemoryCloud()

        // Then
        XCTAssertTrue(ben.manager.getItems().isEmpty)
        XCTAssertNil(server { $0.rows[self.key(item.id)] })
        let recovery = try String(
            contentsOf: ben.documentsURL.appendingPathComponent(MemoryManager.recoveryFileName), encoding: .utf8
        )
        XCTAssertTrue(recovery.contains("Ann's fact"))
    }

    func test_unknownUser_refusedEditLocksTheMemoryAndRestoresTheOwnersCopy() async throws {
        // Given: the key cannot read its own user, so ownership only shows when LiteLLM refuses a change.
        let (ann, ben) = (try makeDevice(user: "ann"), try makeDevice(user: "ben"))
        let item = MemoryItem(content: "Ann's fact")
        try await ann.manager.add(item)
        try await ben.manager.synchronizeMemoryCloud()
        XCTAssertTrue(ben.manager.getMemoryCloudStatuses().isEmpty)

        // When
        var edited = try XCTUnwrap(ben.manager.getItems().first)
        edited.content = "Ben's edit"
        try await ben.manager.update(edited)

        // Then
        XCTAssertEqual(ben.manager.getMemoryCloudStatuses(), [item.id: .refused])
        try await ben.manager.synchronizeMemoryCloud()
        XCTAssertEqual(ben.manager.getItems().map(\.content), ["Ann's fact"])
        XCTAssertEqual(ben.manager.getMemoryCloudStatuses(), [item.id: .teammate])
    }

    func test_unknownUser_isLearnedFromTheFirstStoredMemory() async throws {
        let (ann, ben) = (try makeDevice(user: "ann"), try makeDevice(user: "ben"))
        let item = MemoryItem(content: "Ann's fact")
        try await ann.manager.add(item)

        try await ben.manager.add(MemoryItem(content: "Ben's fact"))
        try await ben.manager.synchronizeMemoryCloud()

        XCTAssertEqual(ben.manager.getMemoryCloudStatuses(), [item.id: .teammate])
    }

    func test_keyOfAnotherUser_locksTheFormerUsersMemories() async throws {
        server { $0.exposesUser = true }
        let ann = try makeDevice(user: "ann")
        let item = MemoryItem(content: "Ann's fact")
        try await ann.manager.add(item)

        let ben = try MemoryCloudTestDevice(host: host, user: "ben", documentsURL: ann.documentsURL)
        try await ben.manager.synchronizeMemoryCloud()

        XCTAssertEqual(ben.manager.getMemoryCloudStatuses(), [item.id: .teammate])
    }

    // MARK: - Failures

    func test_synchronize_rejectedMemory_doesNotBlockTheOthers() async throws {
        // Given
        let device = try makeDevice(user: "ann")
        device.settings.memoryCloudSyncEnabled = false
        let items = ["One", "Two", "Three"].map { MemoryItem(content: $0) }
        for item in items { try await device.manager.add(item) }
        device.settings.memoryCloudSyncEnabled = true
        server {
            $0.writeStatusCodes = [self.key(items[0].id): 422, self.key(items[1].id): 409]
        }

        // When
        try await device.manager.synchronizeMemoryCloud()

        // Then
        XCTAssertEqual(device.manager.getMemoryCloudStatuses(), [items[0].id: .rejected, items[1].id: .conflict])
        XCTAssertEqual(server { $0.rows[self.key(items[2].id)]?.value }, "Three")

        // When
        server { $0.writeStatusCodes = [:] }
        try await device.manager.synchronizeMemoryCloud()

        // Then
        XCTAssertTrue(device.manager.getMemoryCloudStatuses().isEmpty)
    }

    func test_serverFailure_marksTheMemoryUntilTheNextSync() async throws {
        let device = try makeDevice(user: "ann")
        let item = MemoryItem(content: "Offline")
        server { $0.writeStatusCode = 500 }
        try await device.manager.add(item)
        XCTAssertEqual(device.manager.getMemoryCloudStatuses(), [item.id: .pending])

        do {
            try await device.manager.synchronizeMemoryCloud()
            XCTFail("Expected the sync to report the outage")
        } catch {
            XCTAssertEqual(device.manager.getMemoryCloudStatuses(), [item.id: .pending])
        }

        server { $0.writeStatusCode = nil }
        try await device.manager.synchronizeMemoryCloud()
        XCTAssertTrue(device.manager.getMemoryCloudStatuses().isEmpty)
    }

    func test_keyLosesTheRoute_doesNotLockOwnMemories() async throws {
        // Given
        let device = try makeDevice(user: "ann")
        let item = MemoryItem(content: "Own")
        try await device.manager.add(item)
        server {
            $0.writeStatusCode = 403
            $0.readStatusCode = 403
        }

        // When
        var edited = try XCTUnwrap(device.manager.getItems().first)
        edited.content = "Edited"
        try await device.manager.update(edited)

        // Then
        XCTAssertEqual(device.manager.getMemoryCloudStatuses(), [item.id: .pending])
        server {
            $0.writeStatusCode = nil
            $0.readStatusCode = nil
        }
        try await device.manager.synchronizeMemoryCloud()
        XCTAssertEqual(server { $0.rows[self.key(item.id)]?.value }, "Edited")
    }

    func test_withoutNamespace_nothingReachesTheServer() async throws {
        let device = try makeDevice(user: "ann")
        device.settings.memoryCloudNamespace = " "

        try await device.manager.add(MemoryItem(content: "Private"))
        try await device.manager.synchronize()
        try await device.manager.synchronizeMemoryCloud()

        XCTAssertEqual(server { $0.writeCount }, 0)
    }

    // MARK: - Notifications

    func test_synchronizeMemoryCloud_notifiesOnlyWhenSomethingChanged() async throws {
        let (ann, ben) = (try makeDevice(user: "ann"), try makeDevice(user: "ben"))
        try await ann.manager.add(MemoryItem(content: "Ann's fact"))
        let changed = expectation(forNotification: MemoryManager.memoryDidChangeExternallyNotification, object: nil)
        try await ben.manager.synchronizeMemoryCloud()
        await fulfillment(of: [changed], timeout: 1)

        let unchanged = expectation(forNotification: MemoryManager.memoryDidChangeExternallyNotification, object: nil)
        unchanged.isInverted = true
        try await ben.manager.synchronizeMemoryCloud()
        await fulfillment(of: [unchanged], timeout: 0.2)
    }

    // MARK: - Private

    private func makeDevice(user: String) throws -> MemoryCloudTestDevice {
        let device = try MemoryCloudTestDevice(host: host, user: user)
        documentsURLs.append(device.documentsURL)
        return device
    }

    @discardableResult
    private func server<Value>(_ body: (inout MockLiteLLMMemoryServer) -> Value) -> Value {
        MockLiteLLMMemoryURLProtocol.withServer(host: host, body)
    }

    private func key(_ id: UUID) -> String {
        "openclient:home:\(id.uuidString)"
    }

    private func assertLocked(
        _ operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            try await operation()
            XCTFail("Expected the memory to be locked", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? MemoryCloudItemError, .locked, file: file, line: line)
        }
    }
}

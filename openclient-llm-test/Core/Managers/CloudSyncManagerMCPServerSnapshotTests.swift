//
//  CloudSyncManagerMCPServerSnapshotTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class CloudSyncManagerMCPServerSnapshotTests: XCTestCase {
    // MARK: - Properties

    private var rootURL: URL!
    private var documentsURL: URL!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        rootURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        documentsURL = rootURL.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documentsURL, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: rootURL)
        rootURL = nil
        documentsURL = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_loadMCPServerSnapshot_withoutFiles_returnsEmptySnapshot() async throws {
        // Given
        let sut = makeManager()

        // When
        let snapshot = try await sut.loadMCPServerSnapshot()

        // Then
        XCTAssertNil(snapshot.servers)
        XCTAssertTrue(snapshot.deletionMarkers.isEmpty)
        XCTAssertNil(snapshot.configurationsData)
        XCTAssertNil(snapshot.deletionMarkerData)
        XCTAssertNil(snapshot.purgeMarker)
    }

    func test_loadMCPServerSnapshot_withTombstonesAndPurgeMarker_filtersEligibleServers() async throws {
        // Given
        let sut = makeManager()
        let freshID = UUID()
        let deletedID = UUID()
        let staleID = UUID()
        let servers = [
            snapshotMCPServer(id: freshID, name: "Fresh", updatedAt: 5_000),
            snapshotMCPServer(id: deletedID, name: "Deleted", updatedAt: 1_000),
            snapshotMCPServer(id: staleID, name: "Stale", updatedAt: 1_000)
        ]
        try SyncJSONCoding.makeEncoder().encode(servers).write(
            to: documentsURL.appendingPathComponent("MCPServerConfigurations.json"), options: .atomic
        )
        let markers = [CloudDeletionMarker(id: deletedID, deletedAt: Date(timeIntervalSince1970: 2_000))]
        try SyncJSONCoding.makeEncoder().encode(markers).write(
            to: documentsURL.appendingPathComponent("MCPServerTombstones.json"), options: .atomic
        )
        let purgeMarker = CloudPurgeMarker(id: UUID(), deletedAt: Date(timeIntervalSince1970: 3_000))
        try SyncJSONCoding.makeEncoder().encode(purgeMarker).write(
            to: documentsURL.appendingPathComponent("CloudPurgeMarker.json"), options: .atomic
        )

        // When
        let snapshot = try await sut.loadMCPServerSnapshot()

        // Then
        XCTAssertEqual(snapshot.servers?.map(\.id), [freshID])
        XCTAssertEqual(snapshot.deletionMarkers.count, 1)
        XCTAssertEqual(snapshot.purgeMarker, purgeMarker)
    }

    func test_applyMCPServerOutput_writesServersAndMarkersSortedByID() async throws {
        // Given
        let sut = makeManager()
        let snapshot = try await sut.loadMCPServerSnapshot()
        let firstID = UUID()
        let secondID = UUID()
        let servers = [
            snapshotMCPServer(id: secondID, name: "Second", updatedAt: 2_000),
            snapshotMCPServer(id: firstID, name: "First", updatedAt: 1_000)
        ]
        let markers = [CloudDeletionMarker(id: firstID, deletedAt: Date(timeIntervalSince1970: 500))]

        // When
        try await sut.applyMCPServerOutput(
            servers: servers, deletionMarkers: markers, basedOn: snapshot
        )

        // Then
        let storedServers = try SyncJSONCoding.makeDecoder().decode(
            [MCPServerConfiguration].self,
            from: Data(contentsOf: documentsURL.appendingPathComponent("MCPServerConfigurations.json"))
        )
        let storedMarkers = try SyncJSONCoding.makeDecoder().decode(
            [CloudDeletionMarker].self,
            from: Data(contentsOf: documentsURL.appendingPathComponent("MCPServerTombstones.json"))
        )
        XCTAssertEqual(storedServers.map(\.id), [firstID, secondID].sorted { $0.uuidString < $1.uuidString })
        XCTAssertEqual(storedMarkers.map(\.id), [firstID])
    }

    func test_applyMCPServerOutput_concurrentChange_rejectsStaleSnapshot() async throws {
        // Given
        let sut = makeManager()
        let snapshot = try await sut.loadMCPServerSnapshot()
        let concurrent = snapshotMCPServer(name: "Concurrent", updatedAt: 2_000)
        try SyncJSONCoding.makeEncoder().encode([concurrent]).write(
            to: documentsURL.appendingPathComponent("MCPServerConfigurations.json"), options: .atomic
        )

        // When
        do {
            try await sut.applyMCPServerOutput(
                servers: [], deletionMarkers: [], basedOn: snapshot
            )
            XCTFail("Expected stale snapshot rejection")
        } catch {
            // Then
            XCTAssertEqual(error as? CloudSyncError, .cloudContentChanged)
        }
    }

    func test_deleteMCPServerFromCloud_removesPayloadAndPersistsTombstone() async throws {
        // Given
        let sut = makeManager()
        let serverID = UUID()
        let server = snapshotMCPServer(id: serverID, name: "Doomed", updatedAt: 1_000)
        try SyncJSONCoding.makeEncoder().encode([server]).write(
            to: documentsURL.appendingPathComponent("MCPServerConfigurations.json"), options: .atomic
        )

        // When
        try await sut.deleteMCPServerFromCloud(serverID, deletedAt: Date(timeIntervalSince1970: 2_000))

        // Then
        let storedServers = try SyncJSONCoding.makeDecoder().decode(
            [MCPServerConfiguration].self,
            from: Data(contentsOf: documentsURL.appendingPathComponent("MCPServerConfigurations.json"))
        )
        let storedMarkers = try SyncJSONCoding.makeDecoder().decode(
            [CloudDeletionMarker].self,
            from: Data(contentsOf: documentsURL.appendingPathComponent("MCPServerTombstones.json"))
        )
        XCTAssertTrue(storedServers.isEmpty)
        XCTAssertEqual(storedMarkers.first?.id, serverID)
    }

    func test_deleteMCPServerFromCloud_newerMarkerReplacesOlderOne() async throws {
        // Given
        let sut = makeManager()
        let serverID = UUID()
        try await sut.deleteMCPServerFromCloud(serverID, deletedAt: Date(timeIntervalSince1970: 1_000))

        // When
        try await sut.deleteMCPServerFromCloud(serverID, deletedAt: Date(timeIntervalSince1970: 2_000))

        // Then
        let storedMarkers = try SyncJSONCoding.makeDecoder().decode(
            [CloudDeletionMarker].self,
            from: Data(contentsOf: documentsURL.appendingPathComponent("MCPServerTombstones.json"))
        )
        XCTAssertEqual(storedMarkers.count, 1)
        XCTAssertEqual(storedMarkers.first?.deletedAt, Date(timeIntervalSince1970: 2_000))
    }
}

// MARK: - Private

private extension CloudSyncManagerMCPServerSnapshotTests {
    func makeManager() -> CloudSyncManager {
        CloudSyncManager(containerProvider: FixedCloudContainerProvider(url: rootURL))
    }
}

private func snapshotMCPServer(
    id: UUID = UUID(),
    name: String,
    updatedAt: TimeInterval
) -> MCPServerConfiguration {
    MCPServerConfiguration(
        id: id,
        displayName: name,
        url: "https://mcp.example.com",
        transport: .auto,
        authType: .none,
        updatedAt: Date(timeIntervalSince1970: updatedAt)
    )
}

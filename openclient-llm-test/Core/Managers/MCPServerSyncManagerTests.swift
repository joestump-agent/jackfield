//
//  MCPServerSyncManagerTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class MCPServerSyncManagerTests: XCTestCase {
    func test_synchronize_localOnlyServer_uploadsToCloud() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let server = personalServer(name: "Only A", updatedAt: 1_000)
        harness.deviceA.settings.setPersonalMCPServers([server])

        // When
        let result = await harness.synchronize(harness.deviceA)

        // Then
        XCTAssertEqual(result.outcomes[.mcpServers], .synchronized)
        let snapshot = try await harness.deviceA.cloud.loadMCPServerSyncSnapshot()
        XCTAssertEqual(snapshot.servers?.map(\.displayName), ["Only A"])
    }

    func test_synchronize_cloudOnlyServer_downloadsToLocal() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let server = personalServer(name: "From A", updatedAt: 1_000)
        harness.deviceA.settings.setPersonalMCPServers([server])
        _ = await harness.synchronize(harness.deviceA)

        // When
        _ = await harness.synchronize(harness.deviceB)

        // Then
        XCTAssertEqual(harness.deviceB.settings.getPersonalMCPServers().map(\.displayName), ["From A"])
    }

    func test_synchronize_newerServersInBothDirections_selectsEachNewestServer() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let firstID = UUID()
        let secondID = UUID()
        harness.deviceA.settings.setPersonalMCPServers([
            personalServer(id: firstID, name: "A old", updatedAt: 1_000),
            personalServer(id: secondID, name: "A new", updatedAt: 4_000)
        ])
        harness.deviceB.settings.setPersonalMCPServers([
            personalServer(id: firstID, name: "B new", updatedAt: 2_000),
            personalServer(id: secondID, name: "B old", updatedAt: 3_000)
        ])

        // When
        _ = await harness.synchronize(harness.deviceA)
        _ = await harness.synchronize(harness.deviceB)
        _ = await harness.synchronize(harness.deviceA)

        // Then
        let values = Dictionary(
            uniqueKeysWithValues: harness.deviceA.settings.getPersonalMCPServers().map { ($0.id, $0.displayName) }
        )
        XCTAssertEqual(values[firstID], "B new")
        XCTAssertEqual(values[secondID], "A new")
        XCTAssertEqual(
            harness.deviceA.settings.getPersonalMCPServers(),
            harness.deviceB.settings.getPersonalMCPServers()
        )
    }

    func test_delete_tombstoneRejectsStaleServerButNewerRecreationSurvives() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let original = personalServer(name: "Original", updatedAt: 1_000)
        harness.deviceA.settings.setPersonalMCPServers([original])
        _ = await harness.synchronize(harness.deviceA)
        _ = await harness.synchronize(harness.deviceB)

        // When
        try await harness.deviceA.cloudDataManagement.deleteMCPServer(id: original.id)
        _ = await harness.synchronize(harness.deviceB)
        XCTAssertTrue(harness.deviceB.settings.getPersonalMCPServers().isEmpty)

        // And
        let recreated = personalServer(id: original.id, name: "Recreated", updatedAt: 4_000_000_000)
        harness.deviceB.settings.setPersonalMCPServers([recreated])
        _ = await harness.synchronize(harness.deviceB)
        _ = await harness.synchronize(harness.deviceA)

        // Then
        XCTAssertEqual(harness.deviceA.settings.getPersonalMCPServers().map(\.displayName), ["Recreated"])
        XCTAssertEqual(harness.deviceB.settings.getPersonalMCPServers().map(\.displayName), ["Recreated"])
    }

    func test_synchronize_serverDeletedOnAnotherDevice_removesLocalSecrets() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let server = personalServer(name: "Shared", authType: .oauth, updatedAt: 1_000)
        let serverId = server.id.uuidString
        harness.deviceA.settings.setPersonalMCPServers([server])
        _ = await harness.synchronize(harness.deviceA)
        _ = await harness.synchronize(harness.deviceB)
        let keychain = MockKeychainManager()
        keychain.setMCPServerBearerToken("token", serverId: serverId)
        keychain.setMCPServerOAuthCredentials(accessToken: "access", refreshToken: "refresh", serverId: serverId)
        keychain.setMCPServerOAuthClient(clientID: "client", clientSecret: nil, serverId: serverId)
        let sut = MCPServerSyncManager(
            settingsManager: harness.deviceB.settings,
            keychainManager: keychain,
            cloudSyncManager: harness.deviceB.cloud,
            mutationGate: CloudSynchronizationMutationGate(),
            categoryOperationGate: CloudCategoryOperationGate()
        )

        // When
        try await harness.deviceA.cloudDataManagement.deleteMCPServer(id: server.id)
        try await sut.synchronize()

        // Then
        XCTAssertTrue(harness.deviceB.settings.getPersonalMCPServers().isEmpty)
        XCTAssertNil(keychain.getMCPServerBearerToken(serverId: serverId))
        XCTAssertNil(keychain.getMCPServerOAuthCredentials(serverId: serverId))
        XCTAssertNil(keychain.getMCPServerOAuthClient(serverId: serverId))
    }

    func test_synchronize_disjointServers_convergesInBothDirections() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let fromA = personalServer(name: "Only A", updatedAt: 1_000)
        let fromB = personalServer(name: "Only B", updatedAt: 2_000)
        harness.deviceA.settings.setPersonalMCPServers([fromA])
        harness.deviceB.settings.setPersonalMCPServers([fromB])

        // When
        _ = await harness.synchronize(harness.deviceB)
        _ = await harness.synchronize(harness.deviceA)
        _ = await harness.synchronize(harness.deviceB)

        // Then
        let namesA = Set(harness.deviceA.settings.getPersonalMCPServers().map(\.displayName))
        let namesB = Set(harness.deviceB.settings.getPersonalMCPServers().map(\.displayName))
        XCTAssertEqual(namesA, Set([fromA.displayName, fromB.displayName]))
        XCTAssertEqual(namesB, namesA)
    }

    func test_synchronize_identicalServers_isByteIdempotent() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let server = personalServer(name: "Same", updatedAt: 1_000)
        harness.deviceA.settings.setPersonalMCPServers([server])
        _ = await harness.synchronize(harness.deviceA)
        harness.deviceB.settings.setPersonalMCPServers([server])
        _ = await harness.synchronize(harness.deviceB)
        let cloudBytes = try harness.cloudBytes()

        // When
        let result = await harness.synchronize(harness.deviceA)

        // Then
        XCTAssertEqual(result.outcomes[.mcpServers], .synchronized)
        XCTAssertEqual(try harness.cloudBytes(), cloudBytes)
    }
}

// MARK: - Helpers

private func personalServer(
    id: UUID = UUID(),
    name: String,
    url: String = "https://mcp.example.com",
    transport: MCPServerTransport = .auto,
    authType: MCPServerAuthType = .none,
    updatedAt: TimeInterval
) -> MCPServerConfiguration {
    MCPServerConfiguration(
        id: id,
        displayName: name,
        url: url,
        transport: transport,
        authType: authType,
        updatedAt: Date(timeIntervalSince1970: updatedAt)
    )
}

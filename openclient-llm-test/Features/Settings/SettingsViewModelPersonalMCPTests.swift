//
//  SettingsViewModelPersonalMCPTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SettingsViewModelPersonalMCPTests: XCTestCase {
    // MARK: - Properties

    private var sut: SettingsViewModel!
    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!
    private let server = MCPServerConfiguration(
        id: UUID(),
        displayName: "Fixture",
        url: "https://fixture.test/mcp",
        transport: .streamableHTTP,
        authType: .oauth,
        updatedAt: Date(timeIntervalSince1970: 1_000)
    )
    private var serverId: String { server.id.uuidString }

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        settings.personalMCPServers = [server]
        keychain.setMCPServerOAuthCredentials(accessToken: "access", refreshToken: "refresh", serverId: serverId)
        keychain.setMCPServerOAuthClient(clientID: "client", clientSecret: nil, serverId: serverId)
        sut = SettingsViewModel(
            fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
            fetchSkillsUseCase: MockFetchSkillsUseCase(),
            settingsManager: settings,
            keychainManager: keychain,
            mcpOAuthManager: MCPOAuthManager(settingsManager: settings, keychainManager: keychain),
            cloudSyncManager: MockCloudSyncManager(),
            synchronizeAppDataUseCase: MockSynchronizeAppDataUseCase(),
            cloudSyncCoordinator: MockEnableCloudSyncUseCase(),
            userProfileManager: MockUserProfileManager(),
            cloudSyncRuntimeStore: CloudSyncRuntimeStore(),
            cloudAccountAssociation: MockCloudAccountAssociation(),
            remoteConfigManager: MockRemoteConfigManager()
        )
        sut.send(.viewAppeared)
        sut.send(.personalMCPServerEditorOpened(server.id))
    }

    override func tearDown() async throws {
        sut = nil
        settings = nil
        keychain = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_save_sameOrigin_keepsOAuthCredentials() {
        // When
        sut.send(.personalMCPServerURLChanged("https://fixture.test/mcp/v2"))
        sut.send(.personalMCPServerSaved)

        // Then
        XCTAssertEqual(settings.personalMCPServers.first?.url, "https://fixture.test/mcp/v2")
        XCTAssertNotNil(keychain.getMCPServerOAuthCredentials(serverId: serverId))
    }

    func test_save_differentOrigin_removesOAuthCredentials() {
        // When
        sut.send(.personalMCPServerURLChanged("https://other.test/mcp"))
        sut.send(.personalMCPServerSaved)

        // Then
        XCTAssertEqual(settings.personalMCPServers.first?.url, "https://other.test/mcp")
        XCTAssertNil(keychain.getMCPServerOAuthCredentials(serverId: serverId))
        XCTAssertNil(keychain.getMCPServerOAuthClient(serverId: serverId))
    }

    func test_delete_removesEveryServerSecret() {
        // Given
        keychain.setMCPServerBearerToken("token", serverId: serverId)

        // When
        sut.send(.personalMCPServerDeleted)

        // Then
        XCTAssertTrue(settings.personalMCPServers.isEmpty)
        XCTAssertNil(keychain.getMCPServerBearerToken(serverId: serverId))
        XCTAssertNil(keychain.getMCPServerOAuthCredentials(serverId: serverId))
        XCTAssertNil(keychain.getMCPServerOAuthClient(serverId: serverId))
    }
}

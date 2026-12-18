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
            cloudAccountAssociation: MockCloudAccountAssociation()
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

    private var loadedState: SettingsViewModel.LoadedState? {
        guard case .loaded(let loadedState) = sut.state else { return nil }
        return loadedState
    }

    // MARK: - Tests

    func test_openEditor_carriesStoredIconSettings() {
        // Given
        settings.personalMCPServers = [
            MCPServerConfiguration(
                id: server.id,
                displayName: "Fixture",
                url: server.url,
                transport: .streamableHTTP,
                authType: .oauth,
                updatedAt: Date(timeIntervalSince1970: 1_000),
                iconSource: .selfhSt,
                iconName: "plex"
            )
        ]
        sut.send(.viewAppeared)
        sut.send(.personalMCPServerEditorOpened(server.id))

        // When
        let draft = loadedState?.personalMCPServerDraft

        // Then
        XCTAssertEqual(draft?.iconSource, .selfhSt)
        XCTAssertEqual(draft?.iconName, "plex")
    }

    func test_save_iconSourceAndName_persistsNormalizedName() {
        // When
        sut.send(.personalMCPServerIconSourceChanged(.selfhSt))
        sut.send(.personalMCPServerIconNameChanged("  Plex "))
        sut.send(.personalMCPServerSaved)

        // Then
        XCTAssertEqual(settings.personalMCPServers.first?.iconSource, .selfhSt)
        XCTAssertEqual(settings.personalMCPServers.first?.iconName, "plex")
        XCTAssertNil(loadedState?.personalMCPServerError)
    }

    func test_save_emptyIconName_fallsBackToServerName() {
        // When
        sut.send(.personalMCPServerIconSourceChanged(.simpleIcons))
        sut.send(.personalMCPServerIconNameChanged("   "))
        sut.send(.personalMCPServerSaved)

        // Then
        XCTAssertEqual(settings.personalMCPServers.first?.iconSource, .simpleIcons)
        XCTAssertNil(settings.personalMCPServers.first?.iconName)
        XCTAssertEqual(settings.personalMCPServers.first?.iconReference?.name, "fixture")
    }

    func test_save_off_clearsStoredIconName() {
        // Given
        settings.personalMCPServers = [
            MCPServerConfiguration(
                id: server.id,
                displayName: "Fixture",
                url: server.url,
                transport: .streamableHTTP,
                authType: .oauth,
                updatedAt: Date(timeIntervalSince1970: 1_000),
                iconSource: .simpleIcons,
                iconName: "github"
            )
        ]
        sut.send(.viewAppeared)
        sut.send(.personalMCPServerEditorOpened(server.id))

        // When
        sut.send(.personalMCPServerIconSourceChanged(.off))
        sut.send(.personalMCPServerSaved)

        // Then
        XCTAssertEqual(settings.personalMCPServers.first?.iconSource, .off)
        XCTAssertNil(settings.personalMCPServers.first?.iconName)
        XCTAssertNil(settings.personalMCPServers.first?.iconReference)
    }

    func test_save_invalidIconName_showsErrorAndKeepsServer() {
        // Given
        let storedBefore = settings.personalMCPServers

        // When
        sut.send(.personalMCPServerIconNameChanged("github/icon"))
        sut.send(.personalMCPServerSaved)

        // Then
        XCTAssertEqual(
            loadedState?.personalMCPServerError,
            String(localized: "The icon name may only contain letters, numbers, spaces, and hyphens.")
        )
        XCTAssertEqual(settings.personalMCPServers, storedBefore)
        XCTAssertNotNil(loadedState?.personalMCPServerDraft)
    }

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

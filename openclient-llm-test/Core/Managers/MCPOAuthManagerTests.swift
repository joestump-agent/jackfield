//
//  MCPOAuthManagerTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class MCPOAuthManagerTests: XCTestCase {
    // MARK: - Properties

    private var keychain: MockKeychainManager!
    private var settings: MockSettingsManager!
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
        keychain = MockKeychainManager()
        settings = MockSettingsManager()
        keychain.setMCPServerOAuthCredentials(accessToken: "access-1", refreshToken: "refresh-1", serverId: serverId)
        keychain.setMCPServerOAuthClient(clientID: "client", clientSecret: nil, serverId: serverId)
        settings.setPersonalMCPServerOAuthMetadata(
            MCPServerOAuthMetadata(
                authorizationEndpoint: "https://fixture.test/authorize",
                tokenEndpoint: "https://fixture.test/token",
                issuer: nil,
                accessTokenExpirationDate: nil
            ),
            serverId: serverId
        )
    }

    override func tearDown() async throws {
        keychain = nil
        settings = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_refresh_rotatedToken_replacesStoredCredentials() async throws {
        // Given
        let sut = makeSUT { request in
            XCTAssertEqual(request.refreshToken, "refresh-1")
            return MCPOAuthTokens(accessToken: "access-2", refreshToken: "refresh-2", expirationDate: nil)
        }

        // When
        _ = try await sut.refresh(server: server, rejectedAccessToken: "access-1")

        // Then
        XCTAssertEqual(
            keychain.getMCPServerOAuthCredentials(serverId: serverId),
            MCPServerOAuthCredentials(accessToken: "access-2", refreshToken: "refresh-2")
        )
    }

    func test_refresh_responseWithoutRefreshToken_keepsCurrentRefreshToken() async throws {
        // Given
        let sut = makeSUT { _ in MCPOAuthTokens(accessToken: "access-2", refreshToken: nil, expirationDate: nil) }

        // When
        _ = try await sut.refresh(server: server, rejectedAccessToken: "access-1")

        // Then
        XCTAssertEqual(keychain.getMCPServerOAuthCredentials(serverId: serverId)?.refreshToken, "refresh-1")
    }

    func test_refresh_transientFailure_keepsCredentials() async {
        // Given
        let sut = makeSUT { _ in throw URLError(.notConnectedToInternet) }

        // When
        do {
            _ = try await sut.refresh(server: server, rejectedAccessToken: "access-1")
            XCTFail("Expected the refresh to fail")
        } catch {
            // Then
            XCTAssertTrue(error is URLError)
            XCTAssertEqual(keychain.getMCPServerOAuthCredentials(serverId: serverId)?.refreshToken, "refresh-1")
        }
    }

    func test_refresh_rejectedGrant_removesCredentials() async {
        // Given
        let sut = makeSUT { _ in throw MCPOAuthError.signInRequired }

        // When
        do {
            _ = try await sut.refresh(server: server, rejectedAccessToken: "access-1")
            XCTFail("Expected the refresh to fail")
        } catch {
            // Then
            XCTAssertEqual(error as? MCPOAuthError, .signInRequired)
            XCTAssertNil(keychain.getMCPServerOAuthCredentials(serverId: serverId))
            XCTAssertNil(keychain.getMCPServerOAuthClient(serverId: serverId))
        }
    }

    func test_refresh_concurrentCallers_shareOneExchange() async throws {
        // Given
        var exchangeCount = 0
        let sut = makeSUT { _ in
            exchangeCount += 1
            await Task.yield()
            return MCPOAuthTokens(accessToken: "access-2", refreshToken: "refresh-2", expirationDate: nil)
        }

        // When
        let server = server
        async let first = sut.refresh(server: server, rejectedAccessToken: "access-1")
        async let second = sut.refresh(server: server, rejectedAccessToken: "access-1")
        let results = try await [first, second]

        // Then
        XCTAssertEqual(results.map(\.accessToken), ["access-2", "access-2"])
        XCTAssertEqual(exchangeCount, 1)
    }

    func test_refresh_signedOutDuringExchange_doesNotRestoreCredentials() async {
        // Given
        let sut = makeSUT { [keychain, serverId] _ in
            keychain?.deleteMCPServerOAuthCredentials(serverId: serverId)
            return MCPOAuthTokens(accessToken: "access-2", refreshToken: "refresh-2", expirationDate: nil)
        }

        // When
        do {
            _ = try await sut.refresh(server: server, rejectedAccessToken: "access-1")
            XCTFail("Expected the refresh to fail")
        } catch {
            // Then
            XCTAssertEqual(error as? MCPOAuthError, .signInRequired)
            XCTAssertNil(keychain.getMCPServerOAuthCredentials(serverId: serverId))
        }
    }

    // MARK: - Helpers

    private func makeSUT(performRefresh: @escaping MCPOAuthManager.RefreshPerformer) -> MCPOAuthManager {
        MCPOAuthManager(settingsManager: settings, keychainManager: keychain, performRefresh: performRefresh)
    }
}

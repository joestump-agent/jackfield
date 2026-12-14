//
//  KeychainManagerPersonalMCPServerTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KeychainManagerPersonalMCPServerTests: XCTestCase {
    // MARK: - Properties

    private var sut: KeychainManager!
    private let testService = "wtf.stump.jackfield.tests.mcpserver"

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()

        sut = KeychainManager(service: testService)
        sut.deleteAll()
    }

    override func tearDown() async throws {
        sut.deleteAll()
        sut = nil

        try await super.tearDown()
    }

    // MARK: - Tests — Bearer Tokens

    func test_bearerToken_roundTripsPerServer() {
        // Given
        let serverID = UUID().uuidString

        // When
        sut.setMCPServerBearerToken("token-1", serverId: serverID)

        // Then
        XCTAssertEqual(sut.getMCPServerBearerToken(serverId: serverID), "token-1")
    }

    func test_bearerToken_overwritesPreviousValue() {
        // Given
        let serverID = UUID().uuidString
        sut.setMCPServerBearerToken("old-token", serverId: serverID)

        // When
        sut.setMCPServerBearerToken("new-token", serverId: serverID)

        // Then
        XCTAssertEqual(sut.getMCPServerBearerToken(serverId: serverID), "new-token")
    }

    func test_bearerToken_missingServer_returnsNil() {
        // Then
        XCTAssertNil(sut.getMCPServerBearerToken(serverId: UUID().uuidString))
    }

    // MARK: - Tests — OAuth Credentials

    func test_oauthCredentials_roundTripWithRefreshToken() {
        // Given
        let serverID = UUID().uuidString

        // When
        sut.setMCPServerOAuthCredentials(
            accessToken: "access-1", refreshToken: "refresh-1", serverId: serverID
        )

        // Then
        let credentials = sut.getMCPServerOAuthCredentials(serverId: serverID)
        XCTAssertEqual(credentials?.accessToken, "access-1")
        XCTAssertEqual(credentials?.refreshToken, "refresh-1")
    }

    func test_oauthCredentials_roundTripWithoutRefreshToken() {
        // Given
        let serverID = UUID().uuidString

        // When
        sut.setMCPServerOAuthCredentials(accessToken: "access-1", refreshToken: nil, serverId: serverID)

        // Then
        let credentials = sut.getMCPServerOAuthCredentials(serverId: serverID)
        XCTAssertEqual(credentials?.accessToken, "access-1")
        XCTAssertNil(credentials?.refreshToken)
    }

    func test_oauthClient_roundTripsWithAndWithoutSecret() {
        // Given
        let withSecretID = UUID().uuidString
        let withoutSecretID = UUID().uuidString

        // When
        sut.setMCPServerOAuthClient(clientID: "client-1", clientSecret: "secret-1", serverId: withSecretID)
        sut.setMCPServerOAuthClient(clientID: "client-2", clientSecret: nil, serverId: withoutSecretID)

        // Then
        let withSecret = sut.getMCPServerOAuthClient(serverId: withSecretID)
        XCTAssertEqual(withSecret?.clientID, "client-1")
        XCTAssertEqual(withSecret?.clientSecret, "secret-1")
        let withoutSecret = sut.getMCPServerOAuthClient(serverId: withoutSecretID)
        XCTAssertEqual(withoutSecret?.clientID, "client-2")
        XCTAssertNil(withoutSecret?.clientSecret)
    }

    func test_deleteMCPServerBearerToken_removesStoredToken() {
        // Given
        let serverID = UUID().uuidString
        sut.setMCPServerBearerToken("token-1", serverId: serverID)

        // When
        sut.deleteMCPServerBearerToken(serverId: serverID)

        // Then
        XCTAssertNil(sut.getMCPServerBearerToken(serverId: serverID))
    }

    func test_deleteMCPServerOAuthCredentials_removesStoredCredentials() {
        // Given
        let serverID = UUID().uuidString
        sut.setMCPServerOAuthCredentials(
            accessToken: "access-1", refreshToken: "refresh-1", serverId: serverID
        )

        // When
        sut.deleteMCPServerOAuthCredentials(serverId: serverID)

        // Then
        XCTAssertNil(sut.getMCPServerOAuthCredentials(serverId: serverID))
    }

    // MARK: - Tests — deleteAll

    func test_deleteAll_sweepsAllServerPrefixedItemsAndFixedKeys() {
        // Given
        let firstID = UUID().uuidString
        let secondID = UUID().uuidString
        sut.setServerBaseURL("https://example.com")
        sut.setAPIKey("api-key")
        sut.setMCPServerBearerToken("token-1", serverId: firstID)
        sut.setMCPServerBearerToken("token-2", serverId: secondID)
        sut.setMCPServerOAuthCredentials(
            accessToken: "access-1", refreshToken: "refresh-1", serverId: firstID
        )
        sut.setMCPServerOAuthClient(clientID: "client-2", clientSecret: nil, serverId: secondID)

        // When
        sut.deleteAll()

        // Then
        XCTAssertEqual(sut.getServerBaseURL(), "")
        XCTAssertEqual(sut.getAPIKey(), "")
        XCTAssertNil(sut.getMCPServerBearerToken(serverId: firstID))
        XCTAssertNil(sut.getMCPServerBearerToken(serverId: secondID))
        XCTAssertNil(sut.getMCPServerOAuthCredentials(serverId: firstID))
        XCTAssertNil(sut.getMCPServerOAuthClient(serverId: secondID))
    }
}

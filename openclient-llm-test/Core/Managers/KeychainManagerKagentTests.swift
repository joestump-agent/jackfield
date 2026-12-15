//
//  KeychainManagerKagentTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KeychainManagerKagentTests: XCTestCase {
    // MARK: - Properties

    private var sut: KeychainManager!
    private let testService = "wtf.stump.jackfield.tests.kagent"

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

    // MARK: - Tests

    func test_getKagentCredentials_withoutStoredSession_returnsNil() {
        // Then
        XCTAssertNil(sut.getKagentCredentials())
    }

    func test_setKagentCredentials_roundTripsTokensAndOrigin() {
        // Given
        let expiration = Date(timeIntervalSince1970: 1_700_000_000)
        let credentials = KagentCredentials(
            accessToken: "access-1", refreshToken: "refresh-1", accessTokenExpirationDate: expiration,
            origin: "https://kagent.test", principalID: "user-1", principalLabel: "joe"
        )

        // When
        XCTAssertTrue(sut.setKagentCredentials(credentials))

        // Then
        XCTAssertEqual(sut.getKagentCredentials(), credentials)
    }

    func test_deleteKagentCredentials_removesOnlyKagentSession() {
        // Given
        let serverId = UUID().uuidString
        sut.setMCPServerBearerToken("mcp-token", serverId: serverId)
        sut.setKagentCredentials(KagentCredentials(
            accessToken: "access-1", refreshToken: nil, accessTokenExpirationDate: nil,
            origin: "https://kagent.test", principalID: nil, principalLabel: nil
        ))

        // When
        sut.deleteKagentCredentials()

        // Then
        XCTAssertNil(sut.getKagentCredentials())
        XCTAssertEqual(sut.getMCPServerBearerToken(serverId: serverId), "mcp-token")
    }

    func test_deleteAll_removesKagentSession() {
        // Given
        sut.setKagentCredentials(KagentCredentials(
            accessToken: "access-1", refreshToken: nil, accessTokenExpirationDate: nil,
            origin: "https://kagent.test", principalID: nil, principalLabel: nil
        ))

        // When
        sut.deleteAll()

        // Then
        XCTAssertNil(sut.getKagentCredentials())
    }
}

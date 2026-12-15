//
//  SettingsManagerKagentTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SettingsManagerKagentTests: XCTestCase {
    // MARK: - Properties

    private var sut: SettingsManager!
    private var defaults: UserDefaults!
    private var keychain: MockKeychainManager!
    private let suiteName = "wtf.stump.jackfield.test.kagent"

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        keychain = MockKeychainManager()
        sut = SettingsManager(defaults: defaults, keychainManager: keychain)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        sut = nil
        defaults = nil
        keychain = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_getKagentServerConfiguration_withoutStoredValue_returnsEmpty() {
        // When
        let configuration = sut.getKagentServerConfiguration()

        // Then
        XCTAssertEqual(configuration, .empty)
    }

    func test_setKagentServerConfiguration_roundTrips() {
        // Given
        let configuration = KagentServerConfiguration(
            serverURL: "https://kagent.stump.rocks", issuerURL: "", clientID: "jackfield-ios"
        )

        // When
        sut.setKagentServerConfiguration(configuration)

        // Then
        XCTAssertEqual(sut.getKagentServerConfiguration(), configuration)
    }

    func test_setKagentOAuthMetadata_roundTripsAndClears() {
        // Given
        let metadata = KagentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        )

        // When
        sut.setKagentOAuthMetadata(metadata)

        // Then
        XCTAssertEqual(sut.getKagentOAuthMetadata(), metadata)

        // When
        sut.setKagentOAuthMetadata(nil)

        // Then
        XCTAssertNil(sut.getKagentOAuthMetadata())
    }

    func test_deleteAll_removesKagentPreferencesAndCredentials() {
        // Given
        sut.setKagentServerConfiguration(KagentServerConfiguration(
            serverURL: "https://kagent.stump.rocks", issuerURL: "", clientID: "jackfield-ios"
        ))
        sut.setKagentOAuthMetadata(KagentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        ))
        keychain.setKagentCredentials(KagentCredentials(
            accessToken: "access-1", refreshToken: nil, accessTokenExpirationDate: nil,
            origin: "https://kagent.stump.rocks", principalID: nil, principalLabel: nil
        ))

        // When
        sut.deleteAll()

        // Then
        XCTAssertEqual(sut.getKagentServerConfiguration(), .empty)
        XCTAssertNil(sut.getKagentOAuthMetadata())
        XCTAssertNil(keychain.getKagentCredentials())
    }
}

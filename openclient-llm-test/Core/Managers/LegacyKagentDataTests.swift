//
//  LegacyKagentDataTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Security
import XCTest
@testable import openclient_llm

/// The kagent sign-in was removed without deleting what it stored. These pin that its tokens and
/// settings are deleted at launch and by Reset App Data.
@MainActor
final class LegacyKagentDataTests: XCTestCase {
    // MARK: - Properties

    private let testService = "wtf.stump.jackfield.tests.legacyKagent"
    private let legacyAccount = "wtf.stump.jackfield.kagent.credentials"
    private var keychain: KeychainManager!
    private var defaults: UserDefaults!
    private var suiteName: String!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        keychain = KeychainManager(service: testService)
        keychain.deleteAll()
        suiteName = "LegacyKagentDataTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        keychain.deleteAll()
        keychain = nil
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_removeLegacyKagentData_deletesTheTokensAndTheSettings() {
        // Given: what a device signed in to kagent before the A2A move still holds.
        storeLegacyItem()
        defaults.set(Data("{}".utf8), forKey: "kagentServerConfiguration")
        defaults.set(Data("{}".utf8), forKey: "kagentOAuthMetadata")
        let sut = SettingsManager(defaults: defaults, keychainManager: keychain)

        // When
        sut.removeLegacyKagentData()

        // Then
        XCTAssertFalse(legacyItemExists())
        XCTAssertNil(defaults.object(forKey: "kagentServerConfiguration"))
        XCTAssertNil(defaults.object(forKey: "kagentOAuthMetadata"))
    }

    func test_removeLegacyKagentData_withNothingStored_doesNothing() {
        // Given
        defaults.set(true, forKey: "isOnboardingCompleted")
        let sut = SettingsManager(defaults: defaults, keychainManager: keychain)

        // When
        sut.removeLegacyKagentData()

        // Then
        XCTAssertFalse(legacyItemExists())
        XCTAssertTrue(defaults.bool(forKey: "isOnboardingCompleted"))
    }

    func test_keychainDeleteAll_deletesTheLegacyTokens() {
        // Given
        storeLegacyItem()

        // When: Reset App Data deletes every Keychain item the app owns.
        keychain.deleteAll()

        // Then
        XCTAssertFalse(legacyItemExists())
    }

    func test_settingsDeleteAll_deletesTheLegacySettingsAndTokens() {
        // Given
        storeLegacyItem()
        defaults.set(Data("{}".utf8), forKey: "kagentServerConfiguration")
        defaults.set(Data("{}".utf8), forKey: "kagentOAuthMetadata")
        let sut = SettingsManager(defaults: defaults, keychainManager: keychain)

        // When: Reset App Data.
        sut.deleteAll()

        // Then
        XCTAssertFalse(legacyItemExists())
        XCTAssertNil(defaults.object(forKey: "kagentServerConfiguration"))
        XCTAssertNil(defaults.object(forKey: "kagentOAuthMetadata"))
    }

    // MARK: - Helpers

    /// Writes the item the way the removed kagent sign-in did.
    private func storeLegacyItem() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: testService,
            kSecAttrAccount as String: legacyAccount,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(#"{"accessToken":"a","refreshToken":"r"}"#.utf8)
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        XCTAssertEqual(status, errSecSuccess)
        XCTAssertTrue(legacyItemExists())
    }

    private func legacyItemExists() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: testService,
            kSecAttrAccount as String: legacyAccount,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnData as String: false
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
}

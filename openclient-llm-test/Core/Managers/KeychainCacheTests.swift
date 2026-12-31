//
//  KeychainCacheTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KeychainCacheTests: XCTestCase {
    // MARK: - Properties

    private let scopeKey = "wtf.stump.jackfield.mcpAuthorizationScope"
    private let configurationKey = "wtf.stump.jackfield.serverConfiguration"
    private var store: MockKeychainItemStore!
    private var cache: KeychainCache!
    private var sut: KeychainManager!
    private var other: KeychainManager!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        store = MockKeychainItemStore()
        cache = KeychainCache()
        sut = KeychainManager(service: "tests", itemStore: store, cache: cache)
        other = KeychainManager(service: "tests", itemStore: store, cache: cache)
    }

    override func tearDown() async throws {
        sut = nil
        other = nil
        cache = nil
        store = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Reads

    func test_getters_configuredServer_readTheKeychainOnceForEveryInstance() {
        // Given
        saveServer()
        let before = store.readCount

        // When
        for manager in [sut, other, sut] {
            XCTAssertEqual(manager?.getServerBaseURL(), "https://one.example.com")
            XCTAssertEqual(manager?.getAPIKey(), "first-key")
            XCTAssertEqual(manager?.getCustomHeaders(), [])
            XCTAssertNil(manager?.getChatIDHeaderName())
            XCTAssertEqual(manager?.getIsMemoryCloudSyncEnabled(), false)
        }

        // Then
        XCTAssertEqual(store.readCount - before, 1)
    }

    func test_read_failedRead_isReportedAndNotKept() {
        // Given
        saveServer()
        let credential = A2AAgentCredential(token: "agent-token", origin: "https://agent.example.com")
        XCTAssertTrue(sut.setA2AAgentCredential(credential, agentID: "agent"))
        store.failsReads = true

        // When
        let failed = sut.readA2AAgentCredential(agentID: "agent")
        let urlWhileFailing = sut.getServerBaseURL()
        store.failsReads = false

        // Then
        guard case .failed = failed else { return XCTFail("Expected a failed read") }
        XCTAssertEqual(urlWhileFailing, "")
        XCTAssertEqual(sut.getA2AAgentCredential(agentID: "agent"), credential)
        XCTAssertEqual(sut.getServerBaseURL(), "https://one.example.com")
    }

    func test_setMemoryCloudNamespace_failedRead_keepsTheStoredServer() {
        // Given
        saveServer()
        let stored = store.items[configurationKey]
        store.failsReads = true

        // When
        sut.setMemoryCloudNamespace("home")

        // Then
        XCTAssertNotNil(stored)
        XCTAssertEqual(store.items[configurationKey], stored)
    }

    func test_read_absentItem_isAskedForAgain() {
        // Given
        XCTAssertNil(sut.getMCPAuthorizationScope())

        // When: something outside the app's managers adds the item.
        store.items[scopeKey] = Data("restored".utf8)

        // Then
        XCTAssertEqual(sut.getMCPAuthorizationScope(), "restored")
    }

    func test_read_differentServices_doNotShareValues() {
        // Given
        let separate = KeychainManager(service: "other", itemStore: MockKeychainItemStore(), cache: cache)
        saveServer()
        XCTAssertEqual(sut.getAPIKey(), "first-key")

        // Then
        XCTAssertEqual(separate.getAPIKey(), "")
        separate.deleteAll()
        store.failsReads = true
        XCTAssertEqual(sut.getAPIKey(), "first-key", "Resetting one service must keep the other's values")
    }

    // MARK: - Tests — Changes

    func test_set_otherInstance_servesTheNewValue() {
        // Given
        saveServer()
        XCTAssertEqual(sut.getAPIKey(), "first-key")

        // When
        XCTAssertTrue(other.setServerConfiguration(serverBaseURL: "https://two.example.com", apiKey: "second-key"))

        // Then
        XCTAssertEqual(sut.getServerBaseURL(), "https://two.example.com")
        XCTAssertEqual(sut.getAPIKey(), "second-key")
    }

    func test_set_failedWrite_servesTheStoredValue() {
        // Given
        XCTAssertTrue(sut.setMCPAuthorizationScope("first"))
        XCTAssertEqual(sut.getMCPAuthorizationScope(), "first")
        store.failsWrites = true

        // When
        XCTAssertFalse(sut.setMCPAuthorizationScope("second"))

        // Then
        XCTAssertEqual(sut.getMCPAuthorizationScope(), "first")
    }

    func test_set_readBack_asksTheKeychain() {
        // Given: a Keychain that reports a write it did not keep.
        XCTAssertTrue(sut.setMCPAuthorizationScope("first"))
        XCTAssertEqual(sut.getMCPAuthorizationScope(), "first")
        store.dropsWrites = true

        // When
        XCTAssertTrue(sut.setMCPAuthorizationScope("second"))

        // Then
        XCTAssertEqual(sut.getMCPAuthorizationScope(), "first")
    }

    func test_read_overlappingWrite_doesNotRestoreTheOldValue() {
        // Given
        XCTAssertTrue(sut.setMCPAuthorizationScope("old"))
        store.onNextRead = { [other] in XCTAssertEqual(other?.setMCPAuthorizationScope("new"), true) }

        // When: the read has the old value in hand when the write lands.
        XCTAssertEqual(sut.getMCPAuthorizationScope(), "old")

        // Then
        XCTAssertEqual(sut.getMCPAuthorizationScope(), "new")
        XCTAssertEqual(other.getMCPAuthorizationScope(), "new")
    }

    func test_read_startedDuringWrite_doesNotRestoreTheOldValue() {
        // Given
        XCTAssertTrue(sut.setMCPAuthorizationScope("old"))
        store.onNextWrite = { [other] in XCTAssertEqual(other?.getMCPAuthorizationScope(), "old") }

        // When
        XCTAssertTrue(sut.setMCPAuthorizationScope("new"))

        // Then
        XCTAssertEqual(sut.getMCPAuthorizationScope(), "new")
    }

    func test_read_overlappingDelete_doesNotRestoreTheCredential() {
        // Given
        let credential = A2AAgentCredential(token: "agent-token", origin: "https://agent.example.com")
        XCTAssertTrue(sut.setA2AAgentCredential(credential, agentID: "agent"))
        store.onNextRead = { [other] in XCTAssertEqual(other?.deleteA2AAgentCredentialChecked(agentID: "agent"), true) }

        // When
        XCTAssertEqual(sut.getA2AAgentCredential(agentID: "agent"), credential)

        // Then
        XCTAssertNil(sut.getA2AAgentCredential(agentID: "agent"))
    }

    // MARK: - Tests — Reset and sign-out

    func test_deleteAll_leavesNothingToServe() {
        // Given
        saveServer()
        XCTAssertTrue(sut.setMCPAuthorizationScope("scope"))
        XCTAssertTrue(sut.setSpeechServerAPIKey("speech-key"))
        XCTAssertTrue(sut.setMCPServerBearerToken("bearer", serverId: "server"))
        XCTAssertTrue(sut.setA2AAgentCredential(
            A2AAgentCredential(token: "agent-token", origin: "https://agent.example.com"), agentID: "agent"
        ))
        readEverything(from: sut)

        // When
        other.deleteAll()

        // Then
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(sut.getServerBaseURL(), "")
        XCTAssertEqual(sut.getAPIKey(), "")
        XCTAssertNil(sut.getMCPAuthorizationScope())
        XCTAssertEqual(sut.getSpeechServerAPIKey(), "")
        XCTAssertNil(sut.getMCPServerBearerToken(serverId: "server"))
        XCTAssertNil(sut.getA2AAgentCredential(agentID: "agent"))
    }

    func test_oauthSignIns_changedOutsideTheManagers_areReadEachTime() throws {
        // Given: a refresh token another copy of the app replaced must not be sent again.
        XCTAssertTrue(sut.setMCPServerOAuthCredentials(
            accessToken: "access", refreshToken: "first", serverId: "server"
        ))
        XCTAssertEqual(sut.getMCPServerOAuthCredentials(serverId: "server")?.refreshToken, "first")
        let key = try XCTUnwrap(store.items.keys.first { $0.hasSuffix("oauthRefreshToken") })

        // When
        store.items[key] = Data("second".utf8)

        // Then
        XCTAssertEqual(sut.getMCPServerOAuthCredentials(serverId: "server")?.refreshToken, "second")
    }

    // MARK: - Helpers

    private func saveServer() {
        XCTAssertTrue(sut.setServerConfiguration(serverBaseURL: "https://one.example.com", apiKey: "first-key"))
    }

    private func readEverything(from manager: KeychainManager) {
        XCTAssertEqual(manager.getAPIKey(), "first-key")
        XCTAssertEqual(manager.getMCPAuthorizationScope(), "scope")
        XCTAssertEqual(manager.getSpeechServerAPIKey(), "speech-key")
        XCTAssertEqual(manager.getMCPServerBearerToken(serverId: "server"), "bearer")
        XCTAssertNotNil(manager.getA2AAgentCredential(agentID: "agent"))
    }
}

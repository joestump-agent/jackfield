//
//  KeychainManagerTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KeychainManagerTests: XCTestCase {
    // MARK: - Properties

    private var sut: KeychainManager!
    private let testService = "wtf.stump.jackfield.tests"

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

    // MARK: - Tests — Server Base URL

    func test_getServerBaseURL_whenEmpty_returnsEmptyString() {
        // Then
        XCTAssertEqual(sut.getServerBaseURL(), "")
    }

    func test_setServerBaseURL_storesValue() {
        // When
        sut.setServerBaseURL("https://example.com")

        // Then
        XCTAssertEqual(sut.getServerBaseURL(), "https://example.com")
    }

    func test_setServerBaseURL_overwritesPreviousValue() {
        // Given
        sut.setServerBaseURL("https://old.com")

        // When
        sut.setServerBaseURL("https://new.com")

        // Then
        XCTAssertEqual(sut.getServerBaseURL(), "https://new.com")
    }

    // MARK: - Tests — API Key

    func test_getAPIKey_whenEmpty_returnsEmptyString() {
        // Then
        XCTAssertEqual(sut.getAPIKey(), "")
    }

    func test_setAPIKey_storesValue() {
        // When
        sut.setAPIKey("sk-test-key-123")

        // Then
        XCTAssertEqual(sut.getAPIKey(), "sk-test-key-123")
    }

    func test_setAPIKey_overwritesPreviousValue() {
        // Given
        sut.setAPIKey("sk-old-key")

        // When
        sut.setAPIKey("sk-new-key")

        // Then
        XCTAssertEqual(sut.getAPIKey(), "sk-new-key")
    }

    func test_setServerConfiguration_validValues_storesURLAndAPIKeyTogether() {
        // Given
        let serverURL = "https://example.com"
        let apiKey = "sk-test-key"

        // When
        let didSave = sut.setServerConfiguration(serverBaseURL: serverURL, apiKey: apiKey)

        // Then
        XCTAssertTrue(didSave)
        XCTAssertEqual(sut.getServerBaseURL(), serverURL)
        XCTAssertEqual(sut.getAPIKey(), apiKey)
    }

    // MARK: - Tests — Memory Cloud

    func test_setServerConfiguration_memoryCloudSettingsStayOnlyOnTheSameServer() {
        // Given
        _ = sut.setServerConfiguration(serverBaseURL: "https://one.test", apiKey: "a")
        sut.setIsMemoryCloudSyncEnabled(true)
        sut.setMemoryCloudNamespace("home")

        // When
        _ = sut.setServerConfiguration(serverBaseURL: "https://ONE.test/", apiKey: "b")

        // Then
        XCTAssertTrue(sut.getIsMemoryCloudSyncEnabled())
        XCTAssertEqual(sut.getMemoryCloudNamespace(), "home")

        // When
        _ = sut.setServerConfiguration(serverBaseURL: "https://two.test", apiKey: "b")

        // Then
        XCTAssertFalse(sut.getIsMemoryCloudSyncEnabled())
        XCTAssertEqual(sut.getMemoryCloudNamespace(), "")
    }

    // MARK: - Tests — Delete All

    func test_deleteAll_removesAllStoredValues() {
        // Given
        sut.setServerBaseURL("https://example.com")
        sut.setAPIKey("sk-test-key")
        XCTAssertTrue(sut.setMCPAuthorizationScope("scope"))

        // When
        sut.deleteAll()

        // Then
        XCTAssertEqual(sut.getServerBaseURL(), "")
        XCTAssertEqual(sut.getAPIKey(), "")
        XCTAssertNil(sut.getMCPAuthorizationScope())
    }

    // MARK: - Tests — Isolation

    func test_differentInstances_withSameService_shareData() {
        // Given
        sut.setAPIKey("shared-key")

        // When
        let otherInstance = KeychainManager(service: testService)

        // Then
        XCTAssertEqual(otherInstance.getAPIKey(), "shared-key")

        otherInstance.deleteAll()
    }

    func test_differentServices_doNotShareData() {
        // Given
        sut.setAPIKey("service-a-key")

        // When
        let otherService = KeychainManager(service: "wtf.stump.jackfield.tests.other")

        // Then
        XCTAssertEqual(otherService.getAPIKey(), "")

        otherService.deleteAll()
    }

    // MARK: - Tests — Speech server API key

    func test_setSpeechServerAPIKey_storesAndReadsKey() {
        // When
        XCTAssertTrue(sut.setSpeechServerAPIKey("speech-key"))

        // Then
        XCTAssertEqual(sut.getSpeechServerAPIKey(), "speech-key")
    }

    func test_setSpeechServerAPIKey_emptyValue_removesKey() {
        // Given
        sut.setSpeechServerAPIKey("speech-key")

        // When
        XCTAssertTrue(sut.setSpeechServerAPIKey(""))

        // Then
        XCTAssertEqual(sut.getSpeechServerAPIKey(), "")
    }

    func test_setSpeechServerAPIKey_keepsChatServerKeySeparate() {
        // When
        sut.setAPIKey("chat-key")
        sut.setSpeechServerAPIKey("speech-key")

        // Then
        XCTAssertEqual(sut.getAPIKey(), "chat-key")
        XCTAssertEqual(sut.getSpeechServerAPIKey(), "speech-key")
    }
}

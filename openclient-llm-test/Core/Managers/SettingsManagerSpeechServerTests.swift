//
//  SettingsManagerSpeechServerTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SettingsManagerSpeechServerTests: XCTestCase {
    private var sut: SettingsManager!
    private var mockKeychain: MockKeychainManager!
    private var defaults: UserDefaults!
    private let suiteName = "wtf.stump.jackfield.test.speech-server"

    override func setUp() async throws {
        try await super.setUp()

        UserDefaults().removePersistentDomain(forName: suiteName)
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create test UserDefaults")
            return
        }
        self.defaults = defaults
        mockKeychain = MockKeychainManager()
        sut = SettingsManager(defaults: defaults, keychainManager: mockKeychain)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        sut = nil
        mockKeychain = nil
        defaults = nil

        try await super.tearDown()
    }

    func test_getSpeechServerConfiguration_noStoredValues_returnsNotConfigured() {
        // Then
        XCTAssertEqual(sut.getSpeechServerConfiguration(), SpeechServerConfiguration(
            serverBaseURL: "",
            apiKey: "",
            transcriptionModelId: "",
            speechModelId: "",
            voice: TTSVoice.alloy.rawValue
        ))
        XCTAssertFalse(sut.getSpeechServerConfiguration().usesServerTranscription)
        XCTAssertFalse(sut.getSpeechServerConfiguration().usesServerSpeech)
    }

    func test_setSpeechServerConfiguration_validValues_roundTripsAndStoresKeyOnlyInKeychain() {
        // Given
        let configuration = SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "speech-secret",
            transcriptionModelId: "whisper",
            speechModelId: "kokoro",
            voice: "af_heart"
        )

        // When
        XCTAssertTrue(sut.setSpeechServerConfiguration(configuration))
        let stored = SettingsManager(defaults: defaults, keychainManager: mockKeychain).getSpeechServerConfiguration()

        // Then
        XCTAssertEqual(stored, configuration)
        XCTAssertTrue(stored.usesServerTranscription)
        XCTAssertTrue(stored.usesServerSpeech)
        XCTAssertEqual(mockKeychain.speechServerAPIKey, "speech-secret")
        XCTAssertEqual(mockKeychain.apiKey, "")
        XCTAssertFalse(defaults.dictionaryRepresentation().values.contains { "\($0)".contains("speech-secret") })
    }

    func test_setSpeechServerConfiguration_untrimmedValues_trimsFieldsAndDefaultsEmptyVoice() {
        // When
        XCTAssertTrue(sut.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: " https://speech.invalid/v1 ",
            apiKey: " key ",
            transcriptionModelId: " whisper ",
            speechModelId: "",
            voice: " "
        )))

        // Then
        XCTAssertEqual(sut.getSpeechServerConfiguration(), SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: " key ",
            transcriptionModelId: "whisper",
            speechModelId: "",
            voice: TTSVoice.alloy.rawValue
        ))
    }

    func test_setSpeechServerConfiguration_invalidURL_returnsFalseAndKeepsPreviousValues() {
        // Given
        XCTAssertTrue(sut.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "",
            transcriptionModelId: "whisper",
            speechModelId: "",
            voice: ""
        )))
        let previous = sut.getSpeechServerConfiguration()

        // When
        XCTAssertFalse(sut.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "speech.invalid/v1",
            apiKey: "",
            transcriptionModelId: "other",
            speechModelId: "",
            voice: ""
        )))

        // Then
        XCTAssertEqual(sut.getSpeechServerConfiguration(), previous)
        XCTAssertNotNil(SpeechServerConfiguration.validationError(serverBaseURL: "speech.invalid/v1"))
        XCTAssertNotNil(SpeechServerConfiguration.validationError(serverBaseURL: "ftp://speech.invalid/v1"))
        XCTAssertNil(SpeechServerConfiguration.validationError(serverBaseURL: "http://speech.invalid:8000/v1"))
    }

    func test_setSpeechServerConfiguration_emptyURL_clearsConfiguration() {
        // Given
        XCTAssertTrue(sut.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "key",
            transcriptionModelId: "whisper",
            speechModelId: "kokoro",
            voice: "af_heart"
        )))

        // When
        XCTAssertTrue(sut.setSpeechServerConfiguration(.empty))

        // Then
        XCTAssertEqual(sut.getSpeechServerConfiguration(), SpeechServerConfiguration(
            serverBaseURL: "",
            apiKey: "",
            transcriptionModelId: "",
            speechModelId: "",
            voice: TTSVoice.alloy.rawValue
        ))
    }

    func test_setSpeechServerConfiguration_keychainWriteFails_returnsFalseAndStoresNothing() {
        // Given
        mockKeychain.persistsSpeechServerAPIKey = false

        // When
        XCTAssertFalse(sut.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "key",
            transcriptionModelId: "whisper",
            speechModelId: "",
            voice: ""
        )))

        // Then
        XCTAssertEqual(sut.getSpeechServerConfiguration().serverBaseURL, "")
        XCTAssertEqual(sut.getSpeechServerConfiguration().transcriptionModelId, "")
    }

    func test_deleteAll_clearsSpeechServer() {
        // Given
        XCTAssertTrue(sut.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "key",
            transcriptionModelId: "whisper",
            speechModelId: "kokoro",
            voice: "af_heart"
        )))

        // When
        sut.deleteAll()

        // Then
        XCTAssertEqual(sut.getSpeechServerConfiguration(), SpeechServerConfiguration(
            serverBaseURL: "",
            apiKey: "",
            transcriptionModelId: "",
            speechModelId: "",
            voice: TTSVoice.alloy.rawValue
        ))
    }
}

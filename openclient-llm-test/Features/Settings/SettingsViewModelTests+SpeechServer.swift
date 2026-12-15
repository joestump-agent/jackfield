//
//  SettingsViewModelTests+SpeechServer.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

extension SettingsViewModelTests {
    // MARK: - Tests — Speech server

    func test_send_speechServerURLChanged_withValidURL_savesConfigurationAndClearsError() {
        // Given
        sut.send(.viewAppeared)

        // When
        sut.send(.speechServerURLChanged(" https://speech.invalid/v1 "))
        sut.send(.speechServerAPIKeyChanged("speech-key"))
        sut.send(.speechServerTranscriptionModelChanged("whisper"))

        // Then
        XCTAssertEqual(mockSettingsManager.speechServerConfiguration.serverBaseURL, "https://speech.invalid/v1")
        XCTAssertEqual(mockSettingsManager.speechServerConfiguration.apiKey, "speech-key")
        XCTAssertEqual(mockSettingsManager.speechServerConfiguration.transcriptionModelId, "whisper")
        guard case .loaded(let loadedState) = sut.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertNil(loadedState.speechServerError)
    }

    func test_send_speechServerURLChanged_withInvalidURL_showsErrorAndKeepsSavedConfiguration() {
        // Given
        sut.send(.viewAppeared)
        sut.send(.speechServerURLChanged("https://speech.invalid/v1"))

        // When
        sut.send(.speechServerURLChanged("speech.invalid/v1"))

        // Then
        XCTAssertEqual(mockSettingsManager.speechServerConfiguration.serverBaseURL, "https://speech.invalid/v1")
        guard case .loaded(let loadedState) = sut.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertEqual(
            loadedState.speechServerError,
            String(localized: "The speech server URL must be an http or https address.")
        )
        XCTAssertEqual(loadedState.speechServer.serverBaseURL, "speech.invalid/v1")
    }

    func test_send_speechServerURLChanged_withEmptyURL_clearsSpeechServer() {
        // Given
        mockSettingsManager.speechServerConfiguration = SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "key",
            transcriptionModelId: "whisper",
            speechModelId: "kokoro",
            voice: "af_heart"
        )
        sut.send(.viewAppeared)

        // When
        sut.send(.speechServerURLChanged(""))

        // Then
        XCTAssertEqual(mockSettingsManager.speechServerConfiguration.serverBaseURL, "")
        XCTAssertFalse(mockSettingsManager.speechServerConfiguration.usesServerTranscription)
    }

    func test_send_viewAppeared_loadsStoredSpeechServer() {
        // Given
        mockSettingsManager.speechServerConfiguration = SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "key",
            transcriptionModelId: "whisper",
            speechModelId: "kokoro",
            voice: "af_heart"
        )

        // When
        sut.send(.viewAppeared)

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertEqual(loadedState.speechServer, mockSettingsManager.speechServerConfiguration)
        XCTAssertNil(loadedState.speechServerError)
    }
}

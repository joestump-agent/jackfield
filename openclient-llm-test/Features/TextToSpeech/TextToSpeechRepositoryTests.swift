//
//  TextToSpeechRepositoryTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class TextToSpeechRepositoryTests: XCTestCase {
    private var addedSuites: [String] = []
    private var sessions: [URLSession] = []
    private let chatServerURL = "https://chat.invalid/v1"

    override func tearDown() async throws {
        sessions.forEach { $0.invalidateAndCancel() }
        sessions = []
        addedSuites.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        addedSuites = []
        try await super.tearDown()
    }

    func test_synthesize_speechServerConfigured_sendsTextToSpeechServerWithItsModelAndVoice() async throws {
        // Given
        let settings = try makeSettingsManager()
        XCTAssertTrue(settings.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "speech-key",
            transcriptionModelId: "",
            speechModelId: "kokoro",
            voice: "af_heart"
        )))
        let chatClient = MockAPIClient()
        chatClient.rawDataResult = Data("chat server audio".utf8)
        let sut = TextToSpeechRepository(apiClient: chatClient, settingsManager: settings, session: makeSession())

        // When
        let data = try await sut.synthesize(text: "Hello", model: "chat-tts", voice: "alloy")

        // Then
        let captured = try JSONDecoder().decode(MockMultipartURLProtocol.CapturedRequest.self, from: data)
        XCTAssertEqual(captured.url.absoluteString, "https://speech.invalid/v1/audio/speech")
        XCTAssertEqual(captured.authorization, "Bearer speech-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: captured.body) as? [String: String])
        XCTAssertEqual(body["model"], "kokoro")
        XCTAssertEqual(body["voice"], "af_heart")
        XCTAssertEqual(body["input"], "Hello")
        XCTAssertNil(chatClient.lastRawDataEndpoint)
    }

    func test_synthesize_speechServerWithoutSpeechModel_sendsTextToChatClient() async throws {
        // Given
        let settings = try makeSettingsManager()
        XCTAssertTrue(settings.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "speech-key",
            transcriptionModelId: "whisper",
            speechModelId: "",
            voice: "af_heart"
        )))
        let chatClient = MockAPIClient()
        chatClient.rawDataResult = Data("chat server audio".utf8)
        let sut = TextToSpeechRepository(apiClient: chatClient, settingsManager: settings, session: makeSession())

        // When
        let data = try await sut.synthesize(text: "Hello", model: "chat-tts", voice: "nova")

        // Then
        XCTAssertEqual(data, Data("chat server audio".utf8))
        let body = try chatClientDecodedBody(chatClient)
        XCTAssertEqual(body, ["model": "chat-tts", "input": "Hello", "voice": "nova"])
        XCTAssertEqual(chatClient.lastRawDataEndpoint, "v1/audio/speech")
    }

    func test_synthesize_noSpeechServer_usesChatClientWithGivenModelAndVoice() async throws {
        // Given
        let settings = try makeSettingsManager()
        let chatClient = MockAPIClient()
        chatClient.rawDataResult = Data("chat server audio".utf8)
        let sut = TextToSpeechRepository(apiClient: chatClient, settingsManager: settings, session: makeSession())

        // When
        let data = try await sut.synthesize(text: "Hello", model: "chat-tts", voice: "nova")

        // Then
        XCTAssertEqual(data, Data("chat server audio".utf8))
        let body = try chatClientDecodedBody(chatClient)
        XCTAssertEqual(body, ["model": "chat-tts", "input": "Hello", "voice": "nova"])
    }

    // MARK: - Private

    private func chatClientDecodedBody(_ chatClient: MockAPIClient) throws -> [String: String] {
        let body = try XCTUnwrap(chatClient.lastRawDataBody)
        let data = try JSONEncoder().encode(body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
    }

    private func makeSettingsManager() throws -> SettingsManager {
        let suite = "wtf.stump.jackfield.tests.speech-server.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addedSuites.append(suite)
        let keychain = MockKeychainManager()
        let settings = SettingsManager(defaults: defaults, keychainManager: keychain)
        XCTAssertTrue(settings.setServerConfiguration(serverBaseURL: chatServerURL, apiKey: "chat-key"))
        return settings
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockMultipartURLProtocol.self]
        let session = URLSession(configuration: configuration)
        sessions.append(session)
        return session
    }
}

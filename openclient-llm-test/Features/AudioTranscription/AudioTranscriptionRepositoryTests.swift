//
//  AudioTranscriptionRepositoryTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AudioTranscriptionRepositoryTests: XCTestCase {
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

    func test_transcribe_speechServerConfigured_sendsRecordingToSpeechServerWithItsModel() async throws {
        // Given
        let settings = try makeSettingsManager()
        XCTAssertTrue(settings.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "speech-key",
            transcriptionModelId: "whisper",
            speechModelId: "",
            voice: ""
        )))
        let chatClient = MockAPIClient()
        chatClient.multipartResult = AudioTranscriptionResponse(text: "chat server answered")
        let sut = AudioTranscriptionRepository(
            apiClient: chatClient, settingsManager: settings, session: makeSession()
        )

        // When
        let text = try await sut.transcribe(
            audioData: Data([0x00]), model: "chat-whisper", language: nil, fileName: "recording.m4a"
        )

        // Then
        XCTAssertEqual(text, "Bearer speech-key|https://speech.invalid/v1/audio/transcriptions|whisper")
        XCTAssertNil(chatClient.lastMultipartEndpoint)
    }

    func test_transcribe_speechServerWithoutTranscriptionModel_sendsRecordingToChatClient() async throws {
        // Given
        let settings = try makeSettingsManager()
        XCTAssertTrue(settings.setSpeechServerConfiguration(SpeechServerConfiguration(
            serverBaseURL: "https://speech.invalid/v1",
            apiKey: "",
            transcriptionModelId: " ",
            speechModelId: "kokoro",
            voice: ""
        )))
        let chatClient = MockAPIClient()
        chatClient.multipartResult = AudioTranscriptionResponse(text: "chat server answered")
        let sut = AudioTranscriptionRepository(
            apiClient: chatClient, settingsManager: settings, session: makeSession()
        )

        // When
        let text = try await sut.transcribe(
            audioData: Data([0x00]), model: "chat-whisper", language: "en", fileName: "recording.m4a"
        )

        // Then
        XCTAssertEqual(text, "chat server answered")
        XCTAssertEqual(chatClient.lastMultipartEndpoint, "v1/audio/transcriptions")
        XCTAssertEqual(chatClient.lastMultipartFields, ["model": "chat-whisper", "language": "en"])
    }

    func test_transcribe_noSpeechServer_usesChatClientWithGivenModel() async throws {
        // Given
        let settings = try makeSettingsManager()
        let chatClient = MockAPIClient()
        chatClient.multipartResult = AudioTranscriptionResponse(text: "chat server answered")
        let sut = AudioTranscriptionRepository(
            apiClient: chatClient, settingsManager: settings, session: makeSession()
        )

        // When
        let text = try await sut.transcribe(
            audioData: Data([0x00]), model: "chat-whisper", language: nil, fileName: "recording.m4a"
        )

        // Then
        XCTAssertEqual(text, "chat server answered")
        XCTAssertEqual(chatClient.lastMultipartEndpoint, "v1/audio/transcriptions")
        XCTAssertEqual(chatClient.lastMultipartFields, ["model": "chat-whisper"])
    }

    // MARK: - Private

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
        configuration.protocolClasses = [TranscriptionEchoURLProtocol.self]
        let session = URLSession(configuration: configuration)
        sessions.append(session)
        return session
    }
}

// Answers a multipart upload with the request's destination, credentials and model as the transcript text.
private final class TranscriptionEchoURLProtocol: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let body = request.httpBody ?? request.httpBodyStream?.readFully(),
              let response = HTTPURLResponse(
                  url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? "none"
        let model = (String(data: body, encoding: .utf8) ?? "").multipartField(named: "model") ?? ""
        let text = "\(authorization)|\(url.absoluteString)|\(model)"
        let data = try? JSONEncoder().encode(TranscriptionEcho(text: text))
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let data {
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotDecodeRawData))
        }
    }

    override func stopLoading() {}
}

private struct TranscriptionEcho: Encodable {
    let text: String
}

private extension InputStream {
    func readFully() -> Data? {
        open()
        defer { close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return count < 0 ? nil : data }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}

private extension String {
    func multipartField(named name: String) -> String? {
        guard let nameRange = range(of: "name=\"\(name)\"\r\n\r\n") else { return nil }
        let rest = self[nameRange.upperBound...]
        guard let end = rest.range(of: "\r\n") else { return nil }
        return String(rest[..<end.lowerBound])
    }
}

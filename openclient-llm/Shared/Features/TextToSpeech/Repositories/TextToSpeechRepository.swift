//
//  TextToSpeechRepository.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol TextToSpeechRepositoryProtocol: Sendable {
    func synthesize(text: String, model: String, voice: String) async throws -> Data
}

struct TextToSpeechRepository: TextToSpeechRepositoryProtocol {
    // MARK: - Properties

    private let apiClient: APIClientProtocol
    private let settingsManager: any SettingsManagerProtocol
    private let session: URLSession

    // MARK: - Init

    init(
        apiClient: APIClientProtocol = APIClient(),
        settingsManager: any SettingsManagerProtocol = SettingsManager(),
        session: URLSession = .shared
    ) {
        self.apiClient = apiClient
        self.settingsManager = settingsManager
        self.session = session
    }

    // MARK: - Public

    func synthesize(text: String, model: String, voice: String) async throws -> Data {
        // A separate speech server, when one is configured, receives the text and names its own model and voice.
        let speechServer = settingsManager.getSpeechServerConfiguration()
        let client = speechServer.usesServerSpeech
            ? APIClient(session: session, serverBaseURL: speechServer.serverBaseURL, apiKey: speechServer.apiKey)
            : apiClient
        let wireModel = speechServer.usesServerSpeech ? speechServer.speechModelId : LLMModel.serverWireID(for: model)
        let requestVoice = speechServer.usesServerSpeech
            ? SettingsManager.normalizedTTSVoiceId(speechServer.voice) ?? TTSVoice.alloy.rawValue
            : voice
        LogManager.info("synthesize model=\(wireModel) voice=\(requestVoice) chars=\(text.count)")
        let request = TextToSpeechRequest(
            model: wireModel,
            input: text,
            voice: requestVoice
        )

        let data = try await client.rawDataRequest(
            endpoint: "v1/audio/speech",
            body: request
        )
        LogManager.success("synthesize done audioData=\(data.count) bytes")
        return data
    }
}

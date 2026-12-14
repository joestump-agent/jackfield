//
//  AudioTranscriptionRepository.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol AudioTranscriptionRepositoryProtocol: Sendable {
    func transcribe(audioData: Data, model: String, language: String?, fileName: String) async throws -> String
}

struct AudioTranscriptionRepository: AudioTranscriptionRepositoryProtocol {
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

    func transcribe(audioData: Data, model: String, language: String?, fileName: String) async throws -> String {
        // A separate speech server, when one is configured, receives the recording and names its own model.
        let speechServer = settingsManager.getSpeechServerConfiguration()
        let client: any APIClientProtocol = speechServer.usesServerTranscription
            ? APIClient(session: session, serverBaseURL: speechServer.serverBaseURL, apiKey: speechServer.apiKey)
            : apiClient
        let wireModel = speechServer.usesServerTranscription
            ? speechServer.transcriptionModelId
            : LLMModel.serverWireID(for: model)
        LogManager.info("transcribe model=\(wireModel) file=\(fileName) data=\(audioData.count) bytes")
        var fields: [String: String] = ["model": wireModel]
        if let language, !language.isEmpty {
            fields["language"] = language
        }

        let response: AudioTranscriptionResponse = try await client.multipartRequest(
            endpoint: "v1/audio/transcriptions",
            fields: fields,
            file: MultipartFileData(
                field: "file",
                data: audioData,
                fileName: fileName,
                mimeType: "audio/m4a"
            )
        )
        LogManager.success("transcribe done chars=\(response.text.count)")
        return response.text
    }
}

//
//  ResolveAudioModelIdsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - AudioModelIds

struct AudioModelIds: Sendable, Equatable {
    let ttsModelId: String?
    let transcriptionModelId: String
}

// MARK: - ResolveAudioModelIdsUseCase

protocol ResolveAudioModelIdsUseCaseProtocol: Sendable {
    func execute(from models: [LLMModel]) -> AudioModelIds
}

struct ResolveAudioModelIdsUseCase: ResolveAudioModelIdsUseCaseProtocol {
    // MARK: - Properties

    private let settingsManager: SettingsManagerProtocol

    // MARK: - Init

    init(settingsManager: SettingsManagerProtocol = SettingsManager()) {
        self.settingsManager = settingsManager
    }

    // MARK: - Execute

    func execute(from models: [LLMModel]) -> AudioModelIds {
        let speechServer = settingsManager.getSpeechServerConfiguration()
        let ttsModelId: String?
        if speechServer.usesServerSpeech {
            ttsModelId = speechServer.speechModelId
        } else {
            let savedTTSModelId = settingsManager.getSelectedTTSModelId()
            ttsModelId = models.first(where: { $0.id == savedTTSModelId && $0.mode == .audioSpeech })?.id
                ?? models.first(where: { $0.mode == .audioSpeech })?.id
        }

        let transcriptionModelId: String
        if speechServer.usesServerTranscription {
            transcriptionModelId = speechServer.transcriptionModelId
        } else if let savedId = settingsManager.getSelectedSTTModelId(),
                  savedId != LLMModel.appleSpeechRecognition.id {
            transcriptionModelId = models.first(where: {
                $0.id == savedId && $0.mode == .audioTranscription
            })?.id ?? LLMModel.appleSpeechRecognition.id
        } else {
            transcriptionModelId = LLMModel.appleSpeechRecognition.id
        }

        return AudioModelIds(ttsModelId: ttsModelId, transcriptionModelId: transcriptionModelId)
    }
}

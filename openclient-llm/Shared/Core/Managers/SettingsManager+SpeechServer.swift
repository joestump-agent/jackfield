//
//  SettingsManager+SpeechServer.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - SpeechServerConfiguration

/// A speech server configured separately from the chat server. An empty server URL means it is not configured.
nonisolated struct SpeechServerConfiguration: Equatable, Sendable {
    static let empty = SpeechServerConfiguration(
        serverBaseURL: "", apiKey: "", transcriptionModelId: "", speechModelId: "", voice: ""
    )

    var serverBaseURL: String
    var apiKey: String
    var transcriptionModelId: String
    var speechModelId: String
    var voice: String

    /// True when dictation goes to the speech server instead of the chat server.
    var usesServerTranscription: Bool {
        Self.isConfigured(serverBaseURL: serverBaseURL) && Self.normalized(transcriptionModelId) != nil
    }

    /// True when reading aloud goes to the speech server instead of the chat server.
    var usesServerSpeech: Bool {
        Self.isConfigured(serverBaseURL: serverBaseURL) && Self.normalized(speechModelId) != nil
    }

    /// Trims every field. An empty voice falls back to the default voice.
    func normalized() -> SpeechServerConfiguration {
        SpeechServerConfiguration(
            serverBaseURL: Self.normalized(serverBaseURL) ?? "",
            apiKey: apiKey,
            transcriptionModelId: Self.normalized(transcriptionModelId) ?? "",
            speechModelId: Self.normalized(speechModelId) ?? "",
            voice: Self.normalized(voice) ?? TTSVoice.alloy.rawValue
        )
    }

    /// Nil for an empty or valid http(s) server URL, otherwise a localized message without the entered value.
    static func validationError(serverBaseURL: String) -> String? {
        guard let trimmedURL = normalized(serverBaseURL) else { return nil }
        guard let components = URLComponents(string: trimmedURL),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host?.isEmpty == false else {
            return String(localized: "The speech server URL must be an http or https address.")
        }
        return nil
    }

    private static func isConfigured(serverBaseURL: String) -> Bool {
        normalized(serverBaseURL) != nil
    }

    private static func normalized(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - SpeechServer

extension SettingsManager {
    func getSpeechServerConfiguration() -> SpeechServerConfiguration {
        SpeechServerConfiguration(
            serverBaseURL: defaults.string(forKey: Keys.speechServerBaseURL) ?? "",
            apiKey: keychainManager.getSpeechServerAPIKey(),
            transcriptionModelId: defaults.string(forKey: Keys.speechServerTranscriptionModelId) ?? "",
            speechModelId: defaults.string(forKey: Keys.speechServerSpeechModelId) ?? "",
            voice: defaults.string(forKey: Keys.speechServerVoice) ?? TTSVoice.alloy.rawValue
        )
    }

    /// Saves the speech server. Returns false, and stores nothing, when the server URL is not valid or the key
    /// cannot be written to the Keychain.
    @discardableResult
    func setSpeechServerConfiguration(_ configuration: SpeechServerConfiguration) -> Bool {
        let normalized = configuration.normalized()
        guard SpeechServerConfiguration.validationError(serverBaseURL: normalized.serverBaseURL) == nil,
              keychainManager.setSpeechServerAPIKey(normalized.apiKey) else { return false }
        defaults.set(normalized.serverBaseURL, forKey: Keys.speechServerBaseURL)
        defaults.set(normalized.transcriptionModelId, forKey: Keys.speechServerTranscriptionModelId)
        defaults.set(normalized.speechModelId, forKey: Keys.speechServerSpeechModelId)
        defaults.set(normalized.voice, forKey: Keys.speechServerVoice)
        return true
    }
}

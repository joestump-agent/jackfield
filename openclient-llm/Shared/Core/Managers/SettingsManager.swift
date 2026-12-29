//
//  SettingsManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// Safety: UserDefaults is thread-safe per Apple documentation.
// All stored properties are immutable (`let`).
final class SettingsManager: SettingsManagerProtocol, @unchecked Sendable {
    // MARK: - Properties

    enum Keys {
        static let isOnboardingCompleted = "isOnboardingCompleted"
        static let isCloudSyncEnabled = "isCloudSyncEnabled"
        static let lastSuccessfulCloudSyncDate = "lastSuccessfulCloudSyncDate"
        static let acceptedCloudAccountFingerprint = "acceptedCloudAccountFingerprint"
        static let showTokenUsage = "showTokenUsage"
        static let agentDebugDetails = "agentDebugDetails"
        static let isWebSearchEnabled = "isWebSearchEnabled"
        static let selectedTTSModelId = "selectedTTSModelId"
        static let ttsVoicePrefix = "tts_voice_"
        static let selectedSTTModelId = "selectedSTTModelId"
        static let selectedRealtimeModelId = "selectedRealtimeModelId"
        static let selectedVisionModelId = "selectedVisionModelId"
        static let selectedImageGenerationModelId = "selectedImageGenerationModelId"
        static let selectedCustomizationModelId = "selectedCustomizationModelId"
        static let webSearchToolName = "webSearchToolName"
        static let webSearchMaxResults = "webSearchMaxResults"
        static let availableSearchTools = "availableSearchTools"
        static let isPrivacyScreenEnabled = "isPrivacyScreenEnabled"
        static let hasEnoughConversationsForMemoryTip = "hasEnoughConversationsForMemoryTip"
        static let builtInToolEnabledPrefix = "builtInToolEnabled."
        static let desktopCodingWorkspacePath = "desktopCodingWorkspacePath"
        static let enabledMCPToolIds = "enabledMCPToolIds"
        static let enabledSkillIds = "enabledSkillIds"
        static let enabledSkillScope = "enabledSkillScope"
        static let mcpToolPermissionPrefix = "mcpToolPermission."
        static let mcpToolConfigurationPrefix = "mcpToolConfiguration."
        static let mcpDiscoverySequence = "mcpDiscoverySequence"
        static let publishedMCPDiscoverySequence = "publishedMCPDiscoverySequence"
        static let failedMCPServerIds = "failedMCPServerIds"
        static let mcpDiscoveryFailed = "mcpDiscoveryFailed"
        static let personalMCPServers = "personalMCPServers"
        static let personalMCPServerOAuthPrefix = "personalMCPServerOAuth."
        static let a2aAgents = "a2aAgents"
        static let a2aCredentialProvenance = "a2aCredentialProvenance"
        static let a2aHostSignIns = "a2aHostSignIns"
        static let legacyKagentDefaults = ["kagentServerConfiguration", "kagentOAuthMetadata"]
        static let a2aAgentOAuthPrefix = "a2aAgentOAuth."
        static let speechServerBaseURL = "speechServerBaseURL"
        static let speechServerTranscriptionModelId = "speechServerTranscriptionModelId"
        static let speechServerSpeechModelId = "speechServerSpeechModelId"
        static let speechServerVoice = "speechServerVoice"

        static func ttsVoiceKey(forModelId modelId: String) -> String {
            ttsVoicePrefix + LLMModel.serverWireID(for: modelId)
        }

        static func a2aAgentOAuthKey(agentID: String) -> String {
            a2aAgentOAuthPrefix + agentID
        }
    }

    enum LegacyKeys {
        static let serverBaseURL = "serverBaseURL"
        static let apiKey = "apiKey"
    }

    let defaults: UserDefaults
    let keychainManager: KeychainManagerProtocol

    // MARK: - Init

    init(
        defaults: UserDefaults = .standard,
        keychainManager: KeychainManagerProtocol = KeychainManager()
    ) {
        self.defaults = defaults
        self.keychainManager = keychainManager

        migrateToKeychain()
    }

    // MARK: - Public
    func getIsOnboardingCompleted() -> Bool {
        defaults.bool(forKey: Keys.isOnboardingCompleted)
    }

    func setIsOnboardingCompleted(_ value: Bool) {
        defaults.set(value, forKey: Keys.isOnboardingCompleted)
    }

    // Server preferences predate the catalog namespace and store literal wire IDs.
    func serverSelection(forKey key: String) -> String? {
        defaults.string(forKey: key).map(LLMModel.serverCatalogID)
    }

    func getIsCloudSyncEnabled() -> Bool {
        defaults.bool(forKey: Keys.isCloudSyncEnabled)
    }

    func setIsCloudSyncEnabled(_ value: Bool) {
        guard defaults.bool(forKey: Keys.isCloudSyncEnabled) != value else { return }
        defaults.set(value, forKey: Keys.isCloudSyncEnabled)
        NotificationCenter.default.post(name: .cloudSyncIntentDidChange, object: nil)
    }

    func getLastSuccessfulCloudSyncDate() -> Date? {
        defaults.object(forKey: Keys.lastSuccessfulCloudSyncDate) as? Date
    }

    func setLastSuccessfulCloudSyncDate(_ value: Date) {
        defaults.set(value, forKey: Keys.lastSuccessfulCloudSyncDate)
    }

    func getAcceptedCloudAccountFingerprint() -> String? {
        defaults.string(forKey: Keys.acceptedCloudAccountFingerprint)
    }

    func setAcceptedCloudAccountFingerprint(_ value: String) {
        let isLowercaseSHA256 = value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
        guard isLowercaseSHA256 else { return }
        defaults.set(value, forKey: Keys.acceptedCloudAccountFingerprint)
    }

    func getShowTokenUsage() -> Bool {
        defaults.object(forKey: Keys.showTokenUsage) == nil ? true : defaults.bool(forKey: Keys.showTokenUsage)
    }

    func setShowTokenUsage(_ value: Bool) {
        defaults.set(value, forKey: Keys.showTokenUsage)
    }

    func getShowAgentDebugDetails() -> Bool {
        defaults.bool(forKey: Keys.agentDebugDetails)
    }

    func setShowAgentDebugDetails(_ value: Bool) {
        defaults.set(value, forKey: Keys.agentDebugDetails)
    }

    func getIsWebSearchEnabled() -> Bool {
        defaults.bool(forKey: Keys.isWebSearchEnabled)
    }

    func setIsWebSearchEnabled(_ value: Bool) {
        defaults.set(value, forKey: Keys.isWebSearchEnabled)
    }

    func getSelectedTTSModelId() -> String? {
        serverSelection(forKey: Keys.selectedTTSModelId)
    }

    func setSelectedTTSModelId(_ value: String?) {
        defaults.set(value.map(LLMModel.serverWireID), forKey: Keys.selectedTTSModelId)
    }

    func getSelectedTTSVoice(forModelId modelId: String) -> String {
        let storedVoice = defaults.string(forKey: Keys.ttsVoiceKey(forModelId: modelId))
        return Self.normalizedTTSVoiceId(storedVoice) ?? TTSVoice.alloy.rawValue
    }

    static func normalizedTTSVoiceId(_ voice: String?) -> String? {
        guard let voiceId = voice?.trimmingCharacters(in: .whitespacesAndNewlines),
              !voiceId.isEmpty else { return nil }
        return voiceId
    }

    func setSelectedTTSVoice(_ voice: String, forModelId modelId: String) {
        guard let voiceId = Self.normalizedTTSVoiceId(voice) else { return }
        defaults.set(voiceId, forKey: Keys.ttsVoiceKey(forModelId: modelId))
    }

    func getSelectedSTTModelId() -> String? {
        serverSelection(forKey: Keys.selectedSTTModelId)
    }

    func setSelectedSTTModelId(_ value: String?) {
        defaults.set(value.map(LLMModel.serverWireID), forKey: Keys.selectedSTTModelId)
    }

    func getSelectedRealtimeModelId() -> String? {
        serverSelection(forKey: Keys.selectedRealtimeModelId)
    }

    func setSelectedRealtimeModelId(_ value: String?) {
        defaults.set(value.map(LLMModel.serverWireID), forKey: Keys.selectedRealtimeModelId)
    }

    func getSelectedVisionModelId() -> String? {
        serverSelection(forKey: Keys.selectedVisionModelId)
    }

    func setSelectedVisionModelId(_ value: String?) {
        guard getSelectedVisionModelId() != value else { return }
        defaults.set(value.map(LLMModel.serverWireID), forKey: Keys.selectedVisionModelId)
        NotificationCenter.default.post(name: .builtInToolSettingsDidChange, object: nil)
    }

    func getSelectedImageGenerationModelId() -> String? {
        serverSelection(forKey: Keys.selectedImageGenerationModelId)
    }

    func setSelectedImageGenerationModelId(_ value: String?) {
        guard getSelectedImageGenerationModelId() != value else { return }
        defaults.set(value.map(LLMModel.serverWireID), forKey: Keys.selectedImageGenerationModelId)
        NotificationCenter.default.post(name: .builtInToolSettingsDidChange, object: nil)
    }

    func getSelectedCustomizationModelId() -> String? {
        serverSelection(forKey: Keys.selectedCustomizationModelId)
    }

    func setSelectedCustomizationModelId(_ value: String?) {
        let wireValue = value.map(LLMModel.serverWireID)
        guard defaults.string(forKey: Keys.selectedCustomizationModelId) != wireValue else { return }
        defaults.set(wireValue, forKey: Keys.selectedCustomizationModelId)
        NotificationCenter.default.post(name: .customizationModelDidChange, object: nil)
    }

    func getWebSearchToolName() -> String {
        defaults.string(forKey: Keys.webSearchToolName) ?? ""
    }

    func setWebSearchToolName(_ value: String) {
        guard getWebSearchToolName() != value else { return }
        defaults.set(value, forKey: Keys.webSearchToolName)
        NotificationCenter.default.post(name: .builtInToolSettingsDidChange, object: nil)
    }

    func getWebSearchMaxResults() -> Int {
        let stored = defaults.integer(forKey: Keys.webSearchMaxResults)
        return stored > 0 ? stored : 10
    }

    func setWebSearchMaxResults(_ value: Int) {
        defaults.set(value, forKey: Keys.webSearchMaxResults)
    }

    func getAvailableSearchTools() -> [SearchToolItem] {
        guard let data = defaults.data(forKey: Keys.availableSearchTools),
              let tools = try? JSONDecoder().decode([SearchToolItem].self, from: data) else {
            return []
        }
        return tools
    }

    func setAvailableSearchTools(_ tools: [SearchToolItem]) {
        guard let data = try? JSONEncoder().encode(tools) else { return }
        defaults.set(data, forKey: Keys.availableSearchTools)
    }

    func getIsPrivacyScreenEnabled() -> Bool {
        let stored = defaults.object(forKey: Keys.isPrivacyScreenEnabled)
        return stored == nil ? true : defaults.bool(forKey: Keys.isPrivacyScreenEnabled)
    }

    func setIsPrivacyScreenEnabled(_ value: Bool) {
        defaults.set(value, forKey: Keys.isPrivacyScreenEnabled)
    }

    func getHasEnoughConversationsForMemoryTip() -> Bool {
        defaults.bool(forKey: Keys.hasEnoughConversationsForMemoryTip)
    }

    func setHasEnoughConversationsForMemoryTip(_ value: Bool) {
        defaults.set(value, forKey: Keys.hasEnoughConversationsForMemoryTip)
    }

    func deleteAll() {
        let wasCloudSyncEnabled = getIsCloudSyncEnabled()
        removeAllUserPreferenceDefaults()
        keychainManager.deleteAll()
        finishDeleteAll(wasCloudSyncEnabled: wasCloudSyncEnabled)
    }

    /// Revokes every stored A2A OIDC sign-in before deleting either keychain entries or the
    /// metadata needed to retry revocation. A failed revocation leaves local state in place.
    @discardableResult
    func deleteAllChecked() async -> Bool {
        let wasCloudSyncEnabled = getIsCloudSyncEnabled()
        let deleted = await keychainManager.deleteAllChecked { agentID, credentials in
            guard case .found(let metadata) = self.readA2AAgentOAuthMetadata(agentID: agentID),
                  let endpoint = metadata.revocationEndpoint.flatMap(URL.init(string:)) else { return false }
            let credentialValue: String
            let tokenTypeHint: String
            if let refreshToken = credentials.refreshToken, !refreshToken.isEmpty {
                credentialValue = refreshToken
                tokenTypeHint = "refresh_token"
            } else {
                credentialValue = credentials.accessToken
                tokenTypeHint = "access_token"
            }
            guard !credentialValue.isEmpty else { return false }
            return await AppAuthOIDCManager.revokeChecked(
                endpoint: endpoint,
                clientID: A2AAgentOIDCAuthManager.clientID,
                token: credentialValue,
                tokenTypeHint: tokenTypeHint
            )
        }
        guard deleted else { return false }
        removeAllUserPreferenceDefaults()
        finishDeleteAll(wasCloudSyncEnabled: wasCloudSyncEnabled)
        return true
    }

    private func finishDeleteAll(wasCloudSyncEnabled: Bool) {
        resetGlobalChatModelConfiguration()
        resetModelCapabilityOverrides()
        NotificationCenter.default.post(name: .builtInToolSettingsDidChange, object: nil)
        NotificationCenter.default.post(name: .serverConfigurationDidChange, object: nil)
        if wasCloudSyncEnabled {
            NotificationCenter.default.post(name: .cloudSyncIntentDidChange, object: nil)
        }
    }

    private func removeAllUserPreferenceDefaults() {
        defaults.removeObject(forKey: Keys.isOnboardingCompleted)
        Keys.legacyKagentDefaults.forEach(defaults.removeObject(forKey:))
        resetSelectedModel()
        defaults.removeObject(forKey: Keys.isCloudSyncEnabled)
        defaults.removeObject(forKey: Keys.lastSuccessfulCloudSyncDate)
        defaults.removeObject(forKey: Keys.acceptedCloudAccountFingerprint)
        defaults.removeObject(forKey: Keys.showTokenUsage)
        defaults.removeObject(forKey: Keys.agentDebugDetails)
        defaults.removeObject(forKey: Keys.isWebSearchEnabled)
        defaults.removeObject(forKey: Keys.selectedTTSModelId)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Keys.ttsVoicePrefix) {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Keys.selectedSTTModelId)
        defaults.removeObject(forKey: Keys.selectedRealtimeModelId)
        defaults.removeObject(forKey: Keys.selectedVisionModelId)
        defaults.removeObject(forKey: Keys.selectedImageGenerationModelId)
        defaults.removeObject(forKey: Keys.selectedCustomizationModelId)
        defaults.removeObject(forKey: Keys.webSearchToolName)
        defaults.removeObject(forKey: Keys.webSearchMaxResults)
        defaults.removeObject(forKey: Keys.availableSearchTools)
        defaults.removeObject(forKey: Keys.isPrivacyScreenEnabled)
        defaults.removeObject(forKey: Keys.hasEnoughConversationsForMemoryTip)
        for tool in BuiltInTool.allCases {
            defaults.removeObject(forKey: Keys.builtInToolEnabledPrefix + tool.rawValue)
        }
        defaults.removeObject(forKey: Keys.desktopCodingWorkspacePath)
        defaults.removeObject(forKey: Keys.enabledMCPToolIds)
        [Keys.enabledSkillIds, Keys.enabledSkillScope].forEach { defaults.removeObject(forKey: $0) }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Keys.mcpToolPermissionPrefix) {
            defaults.removeObject(forKey: key)
        }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Keys.mcpToolConfigurationPrefix) {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Keys.mcpDiscoverySequence)
        defaults.removeObject(forKey: Keys.publishedMCPDiscoverySequence)
        defaults.removeObject(forKey: Keys.failedMCPServerIds)
        defaults.removeObject(forKey: Keys.mcpDiscoveryFailed)
        defaults.removeObject(forKey: Keys.personalMCPServers)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Keys.personalMCPServerOAuthPrefix) {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Keys.a2aAgents)
        defaults.removeObject(forKey: Keys.a2aCredentialProvenance)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Keys.a2aAgentOAuthPrefix) {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: Keys.a2aHostSignIns)
        defaults.removeObject(forKey: Keys.speechServerBaseURL)
        defaults.removeObject(forKey: Keys.speechServerTranscriptionModelId)
        defaults.removeObject(forKey: Keys.speechServerSpeechModelId)
        defaults.removeObject(forKey: Keys.speechServerVoice)
        defaults.removeObject(forKey: LegacyKeys.serverBaseURL)
        defaults.removeObject(forKey: LegacyKeys.apiKey)
    }

    func getIsBuiltInToolEnabled(_ tool: BuiltInTool) -> Bool {
        let key = Keys.builtInToolEnabledPrefix + tool.rawValue
        return defaults.object(forKey: key) == nil ? tool.isDefaultEnabled : defaults.bool(forKey: key)
    }

    func setIsBuiltInToolEnabled(_ value: Bool, for tool: BuiltInTool) {
        guard getIsBuiltInToolEnabled(tool) != value else { return }
        defaults.set(value, forKey: Keys.builtInToolEnabledPrefix + tool.rawValue)
        NotificationCenter.default.post(name: .builtInToolSettingsDidChange, object: nil)
    }

    func getBuiltInToolPermission(for tool: BuiltInTool) -> MCPToolPermission {
        let rawValue = getMCPToolPermissionRawValue(for: tool.permissionStorageKey)
        return rawValue.flatMap(MCPToolPermission.init(rawValue:)) ?? tool.defaultPermission
    }

    func setBuiltInToolPermission(_ permission: MCPToolPermission, for tool: BuiltInTool) {
        guard getBuiltInToolPermission(for: tool) != permission else { return }
        defaults.set(permission.rawValue, forKey: Keys.mcpToolPermissionPrefix + tool.permissionStorageKey)
        NotificationCenter.default.post(name: .builtInToolSettingsDidChange, object: nil)
    }
}

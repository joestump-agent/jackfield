//
//  SettingsManagerProtocol.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The outcome of reading a settings value without turning an absent or invalid value into a default.
enum SettingsRead<Value>: Sendable where Value: Sendable {
    case found(Value)
    case notFound
    case corrupt
    case failed
}

protocol SettingsManagerProtocol: Sendable {
    func getIsOnboardingCompleted() -> Bool
    func setIsOnboardingCompleted(_ value: Bool)
    func getServerBaseURL() -> String
    func setServerBaseURL(_ value: String)
    func getAPIKey() -> String
    func setAPIKey(_ value: String)
    func getCustomHeaders() -> [ServerHTTPHeader]
    func getChatIDHeaderName() -> String?
    func getSpeechServerConfiguration() -> SpeechServerConfiguration
    @discardableResult func setSpeechServerConfiguration(_ configuration: SpeechServerConfiguration) -> Bool
    @discardableResult func setChatIDHeaderName(_ name: String?) -> Bool
    @discardableResult func setServerConfiguration(
        serverBaseURL: String, apiKey: String, customHeaders: [ServerHTTPHeader], chatIDHeaderName: String?
    ) -> Bool
    func getIsMemoryCloudSyncEnabled() -> Bool
    func setIsMemoryCloudSyncEnabled(_ value: Bool)
    func getMemoryCloudNamespace() -> String
    func setMemoryCloudNamespace(_ value: String)
    func getMCPAuthorizationScope() -> String
    var requiresModelSelection: Bool { get }
    func getSelectedModelId() -> String?
    func setSelectedModelId(_ value: String?)
    func getModelCapabilityOverride(for modelId: String, serverBaseURL: String) -> [LLMModel.Capability]?
    func setModelCapabilityOverride(_ capabilities: [LLMModel.Capability]?, for modelId: String, serverBaseURL: String)
    func getIsCloudSyncEnabled() -> Bool
    func setIsCloudSyncEnabled(_ value: Bool)
    func getLastSuccessfulCloudSyncDate() -> Date?
    func setLastSuccessfulCloudSyncDate(_ value: Date)
    func getAcceptedCloudAccountFingerprint() -> String?
    func setAcceptedCloudAccountFingerprint(_ value: String)
    func getShowTokenUsage() -> Bool
    func setShowTokenUsage(_ value: Bool)
    func getShowAgentDebugDetails() -> Bool
    func setShowAgentDebugDetails(_ value: Bool)
    func getGlobalChatModelConfiguration() -> ChatModelConfiguration
    func setGlobalChatModelConfiguration(_ configuration: ChatModelConfiguration)
    func getIsWebSearchEnabled() -> Bool
    func setIsWebSearchEnabled(_ value: Bool)
    func getSelectedTTSModelId() -> String?
    func setSelectedTTSModelId(_ value: String?)
    func getSelectedTTSVoice(forModelId modelId: String) -> String
    func setSelectedTTSVoice(_ voice: String, forModelId modelId: String)
    func getSelectedSTTModelId() -> String?
    func setSelectedSTTModelId(_ value: String?)
    func getSelectedRealtimeModelId() -> String?
    func setSelectedRealtimeModelId(_ value: String?)
    func getSelectedVisionModelId() -> String?
    func setSelectedVisionModelId(_ value: String?)
    func getSelectedImageGenerationModelId() -> String?
    func setSelectedImageGenerationModelId(_ value: String?)
    func getSelectedCustomizationModelId() -> String?
    func setSelectedCustomizationModelId(_ value: String?)
    func getWebSearchToolName() -> String
    func setWebSearchToolName(_ value: String)
    func getWebSearchMaxResults() -> Int
    func setWebSearchMaxResults(_ value: Int)
    func getAvailableSearchTools() -> [SearchToolItem]
    func setAvailableSearchTools(_ tools: [SearchToolItem])
    func getIsPrivacyScreenEnabled() -> Bool
    func setIsPrivacyScreenEnabled(_ value: Bool)
    func getHasEnoughConversationsForMemoryTip() -> Bool
    func setHasEnoughConversationsForMemoryTip(_ value: Bool)
    func getIsBuiltInToolEnabled(_ tool: BuiltInTool) -> Bool
    func setIsBuiltInToolEnabled(_ value: Bool, for tool: BuiltInTool)
    func getBuiltInToolPermission(for tool: BuiltInTool) -> MCPToolPermission
    func setBuiltInToolPermission(_ permission: MCPToolPermission, for tool: BuiltInTool)
    func getDesktopCodingWorkspacePath() -> String?
    func setDesktopCodingWorkspacePath(_ path: String?)
    func getEnabledMCPToolIds() -> [String]
    func setEnabledMCPToolIds(_ ids: [String])
    func getPersonalMCPServers() -> [MCPServerConfiguration]
    func setPersonalMCPServers(_ servers: [MCPServerConfiguration])
    func getPersonalMCPServerOAuthMetadata(serverId: String) -> MCPServerOAuthMetadata?
    func setPersonalMCPServerOAuthMetadata(_ metadata: MCPServerOAuthMetadata?, serverId: String)
    func getA2AAgents() -> [A2AAgentRecord]
    func setA2AAgents(_ agents: [A2AAgentRecord])
    func getA2AHostSignIns() -> [A2AHostSignIn]
    func setA2AHostSignIns(_ signIns: [A2AHostSignIn])
    func getA2AAgentOAuthMetadata(agentID: String) -> A2AAgentOAuthMetadata?
    func setA2AAgentOAuthMetadata(_ metadata: A2AAgentOAuthMetadata?, agentID: String)
    func getA2ACredentialProvenanceState() -> A2ACredentialProvenanceState
    func setA2ACredentialProvenanceState(_ state: A2ACredentialProvenanceState)
    func readA2AAgents() -> SettingsRead<[A2AAgentRecord]>
    @discardableResult func writeA2AAgents(_ agents: [A2AAgentRecord]) -> Bool
    func readA2AAgentOAuthMetadata(agentID: String) -> SettingsRead<A2AAgentOAuthMetadata>
    @discardableResult func writeA2AAgentOAuthMetadata(
        _ metadata: A2AAgentOAuthMetadata?, agentID: String
    ) -> Bool
    func readA2ACredentialProvenanceState() -> SettingsRead<A2ACredentialProvenanceState>
    @discardableResult func writeA2ACredentialProvenanceState(_ state: A2ACredentialProvenanceState) -> Bool
    func getMCPToolPermissionRawValue(for key: String) -> String?
    func setMCPToolPermissionRawValue(_ value: String, for key: String)
    func setMCPToolPermissionRawValues(_ value: String, for keys: [String])
    func getMCPToolConfigurationKey(for toolId: String) -> String?
    func setMCPToolConfigurationKey(_ key: String, for toolId: String)
    func replaceMCPToolConfigurationKeys(_ keys: [String: String])
    func beginMCPToolDiscovery() -> Int
    func getPublishedMCPToolDiscoveryRevision() -> Int
    func getFailedMCPServerIds() -> Set<String>
    func getIsMCPDiscoveryFailed() -> Bool
    func publishMCPToolDiscoveryFailure(revision: Int) -> Bool
    func publishMCPToolDiscovery(
        revision: Int,
        configurationKeys: [String: String],
        enabledToolIds: [String],
        servers: [MCPServerInfo],
        failedServerIds: Set<String>
    ) -> Bool
    func getEnabledSkillIds() -> [String]
    func setEnabledSkillIds(_ ids: [String])
    func deleteAll()
    /// Checked reset performs asynchronous revocation before removing local state.
    @discardableResult func deleteAllChecked() async -> Bool
}

extension SettingsManagerProtocol {
    // Fail-closed defaults keep existing conformers source-compatible without reporting a
    // successful checked operation when they cannot provide one.
    func readA2AAgents() -> SettingsRead<[A2AAgentRecord]> { .failed }

    @discardableResult
    func writeA2AAgents(_ agents: [A2AAgentRecord]) -> Bool { false }

    func readA2AAgentOAuthMetadata(agentID: String) -> SettingsRead<A2AAgentOAuthMetadata> { .failed }

    @discardableResult
    func writeA2AAgentOAuthMetadata(_ metadata: A2AAgentOAuthMetadata?, agentID: String) -> Bool { false }

    func readA2ACredentialProvenanceState() -> SettingsRead<A2ACredentialProvenanceState> { .failed }

    @discardableResult
    func writeA2ACredentialProvenanceState(_ state: A2ACredentialProvenanceState) -> Bool { false }

    @discardableResult
    func deleteAllChecked() async -> Bool { false }

    func getA2ACredentialProvenanceState() -> A2ACredentialProvenanceState {
        guard case .found(let state) = readA2ACredentialProvenanceState() else {
            return A2ACredentialProvenanceState()
        }
        return state
    }

    func setA2ACredentialProvenanceState(_ state: A2ACredentialProvenanceState) {
        _ = writeA2ACredentialProvenanceState(state)
    }

    @discardableResult
    func setServerConfiguration(serverBaseURL: String, apiKey: String, customHeaders: [ServerHTTPHeader]) -> Bool {
        setServerConfiguration(
            serverBaseURL: serverBaseURL, apiKey: apiKey,
            customHeaders: customHeaders, chatIDHeaderName: getChatIDHeaderName()
        )
    }

    @discardableResult
    func setServerConfiguration(serverBaseURL: String, apiKey: String) -> Bool {
        setServerConfiguration(serverBaseURL: serverBaseURL, apiKey: apiKey, customHeaders: getCustomHeaders())
    }

    func hasValidServerConfiguration() -> Bool {
        let serverURL = getServerBaseURL().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: serverURL),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host?.isEmpty == false else {
            return false
        }
        return true
    }
}

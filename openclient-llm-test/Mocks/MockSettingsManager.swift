//
//  MockSettingsManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Safety: Only used within serialized @MainActor test methods.
final class MockSettingsManager: SettingsManagerProtocol, @unchecked Sendable {
    // MARK: - Properties

    var isOnboardingCompleted: Bool = false
    var serverBaseURL: String = ""
    var apiKey: String = ""
    var customHeaders: [ServerHTTPHeader] = []
    var chatIDHeaderName: String?
    var memoryCloudSyncEnabled: Bool = false
    var memoryCloudNamespace: String = ""
    var speechServerConfiguration = SpeechServerConfiguration.empty
    var mcpAuthorizationScope: String = "test-scope"
    var selectedModelId: String?
    private(set) var requiresModelSelection = false
    var modelCapabilityOverrides: [String: [String: [LLMModel.Capability]]] = [:]
    var selectedTTSModelId: String?
    var selectedSTTModelId: String?
    var selectedRealtimeModelId: String?
    var selectedVisionModelId: String?
    var selectedImageGenerationModelId: String?
    var selectedCustomizationModelId: String?
    var ttsVoices: [String: String] = [:]
    var isCloudSyncEnabled: Bool = false
    var lastSuccessfulCloudSyncDate: Date?
    var acceptedCloudAccountFingerprint: String?
    var showTokenUsage: Bool = true
    var showAgentDebugDetails: Bool = false
    var globalChatModelConfiguration: ChatModelConfiguration = .default
    var isWebSearchEnabled: Bool = false
    var webSearchToolName: String = "brave-search"
    var webSearchMaxResults: Int = 10
    var availableSearchTools: [SearchToolItem] = []
    var isPrivacyScreenEnabled: Bool = true
    var hasEnoughConversationsForMemoryTip: Bool = false
    var disabledBuiltInTools: Set<BuiltInTool> = []
    var desktopCodingWorkspacePath: String?
    var enabledMCPToolIds: [String] = []
    var enabledMCPToolWriteCount = 0
    var personalMCPServers: [MCPServerConfiguration] = []
    var personalMCPServerOAuthMetadata: [String: MCPServerOAuthMetadata] = [:]
    var a2aAgents: [A2AAgentRecord] = []
    var a2aHostSignIns: [A2AHostSignIn] = []
    var a2aAgentOAuthMetadata: [String: A2AAgentOAuthMetadata] = [:]
    var a2aCredentialProvenanceState = A2ACredentialProvenanceState()
    var a2aAgentsReadOverride: SettingsRead<[A2AAgentRecord]>?
    var a2aAgentOAuthMetadataReadOverrides: [String: SettingsRead<A2AAgentOAuthMetadata>] = [:]
    var a2aCredentialProvenanceReadOverride: SettingsRead<A2ACredentialProvenanceState>?
    var failsA2ASettingsWrites = false
    var failsA2AProvenanceStateWrites = false
    var enabledSkillIds: [String] = []
    var enabledSkillWriteCount = 0
    var mcpToolPermissions: [String: MCPToolPermission] = [:]
    var mcpPermissionBatchWriteCount = 0
    var mcpToolConfigurationKeys: [String: String] = [:]
    var mcpDiscoverySequence = 0
    var publishedMCPDiscoverySequence = 0
    var publishedFailedMCPServerIds: Set<String> = []
    var mcpDiscoveryFailed = false
    var deleteAllCalled: Bool = false

    // MARK: - Public

    func getModelCapabilityOverride(for modelId: String, serverBaseURL: String) -> [LLMModel.Capability]? {
        modelCapabilityOverrides[MCPToolInfo.normalizedServerURL(serverBaseURL)]?[modelId]
    }

    func setModelCapabilityOverride(
        _ capabilities: [LLMModel.Capability]?, for modelId: String, serverBaseURL: String
    ) {
        let server = MCPToolInfo.normalizedServerURL(serverBaseURL)
        modelCapabilityOverrides[server, default: [:]][modelId] = capabilities
    }

    func getGlobalChatModelConfiguration() -> ChatModelConfiguration {
        globalChatModelConfiguration
    }

    func setGlobalChatModelConfiguration(_ configuration: ChatModelConfiguration) {
        globalChatModelConfiguration = configuration
    }

    func getIsOnboardingCompleted() -> Bool {
        isOnboardingCompleted
    }

    func setIsOnboardingCompleted(_ value: Bool) {
        isOnboardingCompleted = value
    }

    func getServerBaseURL() -> String {
        serverBaseURL
    }

    func setServerBaseURL(_ value: String) {
        if serverBaseURL != value { mcpAuthorizationScope = UUID().uuidString }
        serverBaseURL = value
    }

    func getAPIKey() -> String {
        apiKey
    }

    func setAPIKey(_ value: String) {
        if apiKey != value { mcpAuthorizationScope = UUID().uuidString }
        apiKey = value
    }

    func getMCPAuthorizationScope() -> String {
        mcpAuthorizationScope
    }

    func getSpeechServerConfiguration() -> SpeechServerConfiguration {
        speechServerConfiguration
    }

    @discardableResult
    func setSpeechServerConfiguration(_ configuration: SpeechServerConfiguration) -> Bool {
        speechServerConfiguration = configuration.normalized()
        return true
    }

    func getSelectedModelId() -> String? {
        selectedModelId
    }

    func setSelectedModelId(_ value: String?) {
        selectedModelId = value
        requiresModelSelection = value == nil
    }

    func getIsCloudSyncEnabled() -> Bool {
        isCloudSyncEnabled
    }

    func setIsCloudSyncEnabled(_ value: Bool) {
        isCloudSyncEnabled = value
    }

    func getLastSuccessfulCloudSyncDate() -> Date? {
        lastSuccessfulCloudSyncDate
    }

    func setLastSuccessfulCloudSyncDate(_ value: Date) {
        lastSuccessfulCloudSyncDate = value
    }

    func getAcceptedCloudAccountFingerprint() -> String? {
        acceptedCloudAccountFingerprint
    }

    func setAcceptedCloudAccountFingerprint(_ value: String) {
        acceptedCloudAccountFingerprint = value
    }

    func getShowTokenUsage() -> Bool {
        showTokenUsage
    }

    func setShowTokenUsage(_ value: Bool) {
        showTokenUsage = value
    }

    func getShowAgentDebugDetails() -> Bool {
        showAgentDebugDetails
    }

    func setShowAgentDebugDetails(_ value: Bool) {
        showAgentDebugDetails = value
    }

    func getIsWebSearchEnabled() -> Bool {
        isWebSearchEnabled
    }

    func setIsWebSearchEnabled(_ value: Bool) {
        isWebSearchEnabled = value
    }

    func getSelectedTTSModelId() -> String? {
        selectedTTSModelId
    }

    func setSelectedTTSModelId(_ value: String?) {
        selectedTTSModelId = value
    }

    func getSelectedTTSVoice(forModelId modelId: String) -> String {
        ttsVoices[modelId] ?? TTSVoice.alloy.rawValue
    }

    func setSelectedTTSVoice(_ voice: String, forModelId modelId: String) {
        ttsVoices[modelId] = voice
    }

    func getSelectedSTTModelId() -> String? {
        selectedSTTModelId
    }

    func setSelectedSTTModelId(_ value: String?) {
        selectedSTTModelId = value
    }

    func getSelectedRealtimeModelId() -> String? {
        selectedRealtimeModelId
    }

    func setSelectedRealtimeModelId(_ value: String?) {
        selectedRealtimeModelId = value
    }

    func getSelectedVisionModelId() -> String? {
        selectedVisionModelId
    }

    func setSelectedVisionModelId(_ value: String?) {
        selectedVisionModelId = value
    }

    func getSelectedImageGenerationModelId() -> String? {
        selectedImageGenerationModelId
    }

    func setSelectedImageGenerationModelId(_ value: String?) {
        selectedImageGenerationModelId = value
    }

    func getSelectedCustomizationModelId() -> String? {
        selectedCustomizationModelId
    }

    func setSelectedCustomizationModelId(_ value: String?) {
        selectedCustomizationModelId = value
    }

    func getWebSearchToolName() -> String {
        webSearchToolName
    }

    func setWebSearchToolName(_ value: String) {
        webSearchToolName = value
    }

    func getWebSearchMaxResults() -> Int {
        webSearchMaxResults
    }

    func setWebSearchMaxResults(_ value: Int) {
        webSearchMaxResults = value
    }

    func getAvailableSearchTools() -> [SearchToolItem] {
        availableSearchTools
    }

    func setAvailableSearchTools(_ tools: [SearchToolItem]) {
        availableSearchTools = tools
    }

    func getIsPrivacyScreenEnabled() -> Bool {
        isPrivacyScreenEnabled
    }

    func setIsPrivacyScreenEnabled(_ value: Bool) {
        isPrivacyScreenEnabled = value
    }

    func getHasEnoughConversationsForMemoryTip() -> Bool {
        hasEnoughConversationsForMemoryTip
    }

    func setHasEnoughConversationsForMemoryTip(_ value: Bool) {
        hasEnoughConversationsForMemoryTip = value
    }

    func deleteAll() {
        modelCapabilityOverrides = [:]
        globalChatModelConfiguration = .default
        isOnboardingCompleted = false
        serverBaseURL = ""
        apiKey = ""
        selectedModelId = nil
        requiresModelSelection = false
        selectedTTSModelId = nil
        selectedSTTModelId = nil
        selectedRealtimeModelId = nil
        selectedVisionModelId = nil
        selectedImageGenerationModelId = nil
        selectedCustomizationModelId = nil
        lastSuccessfulCloudSyncDate = nil
        acceptedCloudAccountFingerprint = nil
        ttsVoices = [:]
        speechServerConfiguration = .empty
        enabledMCPToolIds = []
        enabledSkillIds = []
        mcpToolPermissions = [:]
        mcpToolConfigurationKeys = [:]
        mcpDiscoverySequence = 0
        publishedMCPDiscoverySequence = 0
        publishedFailedMCPServerIds = []
        mcpDiscoveryFailed = false
        mcpAuthorizationScope = UUID().uuidString
        hasEnoughConversationsForMemoryTip = false
        disabledBuiltInTools = []
        desktopCodingWorkspacePath = nil
        deleteAllCalled = true
        customHeaders = []
        chatIDHeaderName = nil
        memoryCloudSyncEnabled = false
        memoryCloudNamespace = ""
        a2aAgents = []
        a2aHostSignIns = []
        a2aAgentOAuthMetadata = [:]
        a2aCredentialProvenanceState = A2ACredentialProvenanceState()
        a2aAgentsReadOverride = nil
        a2aAgentOAuthMetadataReadOverrides = [:]
        a2aCredentialProvenanceReadOverride = nil
        speechServerConfiguration = .empty
    }

    @discardableResult
    func deleteAllChecked() async -> Bool {
        guard !failsA2ASettingsWrites else { return false }
        deleteAll()
        return true
    }
}

extension MockSettingsManager {
    func getA2AAgents() -> [A2AAgentRecord] {
        guard case .found(let agents) = readA2AAgents() else { return [] }
        return agents
    }

    func readA2AAgents() -> SettingsRead<[A2AAgentRecord]> {
        a2aAgentsReadOverride ?? .found(a2aAgents)
    }

    func setA2AAgents(_ agents: [A2AAgentRecord]) {
        _ = writeA2AAgents(agents)
    }

    @discardableResult
    func writeA2AAgents(_ agents: [A2AAgentRecord]) -> Bool {
        guard !failsA2ASettingsWrites else { return false }
        switch readA2AAgents() {
        case .corrupt, .failed:
            return false
        case .notFound, .found:
            break
        }
        a2aAgents = agents
        a2aAgentsReadOverride = nil
        guard case .found(let stored) = readA2AAgents(), stored == agents else { return false }
        return true
    }

    func getA2AHostSignIns() -> [A2AHostSignIn] { a2aHostSignIns }
    func setA2AHostSignIns(_ signIns: [A2AHostSignIn]) { a2aHostSignIns = signIns }

    func getA2AAgentOAuthMetadata(agentID: String) -> A2AAgentOAuthMetadata? {
        guard case .found(let metadata) = readA2AAgentOAuthMetadata(agentID: agentID) else { return nil }
        return metadata
    }

    func readA2AAgentOAuthMetadata(agentID: String) -> SettingsRead<A2AAgentOAuthMetadata> {
        if let override = a2aAgentOAuthMetadataReadOverrides[agentID] { return override }
        guard let metadata = a2aAgentOAuthMetadata[agentID] else { return .notFound }
        return .found(metadata)
    }

    func setA2AAgentOAuthMetadata(_ metadata: A2AAgentOAuthMetadata?, agentID: String) {
        _ = writeA2AAgentOAuthMetadata(metadata, agentID: agentID)
    }

    @discardableResult
    func writeA2AAgentOAuthMetadata(_ metadata: A2AAgentOAuthMetadata?, agentID: String) -> Bool {
        guard !failsA2ASettingsWrites else { return false }
        switch readA2AAgentOAuthMetadata(agentID: agentID) {
        case .corrupt, .failed:
            return false
        case .notFound, .found:
            break
        }
        if let metadata {
            a2aAgentOAuthMetadata[agentID] = metadata
        } else {
            a2aAgentOAuthMetadata.removeValue(forKey: agentID)
        }
        a2aAgentOAuthMetadataReadOverrides.removeValue(forKey: agentID)
        if let metadata {
            guard case .found(let stored) = readA2AAgentOAuthMetadata(agentID: agentID), stored == metadata else {
                return false
            }
        } else {
            guard case .notFound = readA2AAgentOAuthMetadata(agentID: agentID) else { return false }
        }
        return true
    }

    func getA2ACredentialProvenanceState() -> A2ACredentialProvenanceState {
        guard case .found(let state) = readA2ACredentialProvenanceState() else {
            return A2ACredentialProvenanceState()
        }
        return state
    }

    func readA2ACredentialProvenanceState() -> SettingsRead<A2ACredentialProvenanceState> {
        a2aCredentialProvenanceReadOverride ?? .found(a2aCredentialProvenanceState)
    }

    func setA2ACredentialProvenanceState(_ state: A2ACredentialProvenanceState) {
        _ = writeA2ACredentialProvenanceState(state)
    }

    @discardableResult
    func writeA2ACredentialProvenanceState(_ state: A2ACredentialProvenanceState) -> Bool {
        guard !failsA2AProvenanceStateWrites else { return false }
        guard !failsA2ASettingsWrites else { return false }
        switch readA2ACredentialProvenanceState() {
        case .corrupt, .failed:
            return false
        case .notFound, .found:
            break
        }
        a2aCredentialProvenanceState = state
        a2aCredentialProvenanceReadOverride = nil
        guard case .found(let stored) = readA2ACredentialProvenanceState(), stored == state else { return false }
        return true
    }
}

extension MockSettingsManager {
    func getCustomHeaders() -> [ServerHTTPHeader] { customHeaders }
    func getChatIDHeaderName() -> String? { chatIDHeaderName }

    @discardableResult
    func setChatIDHeaderName(_ name: String?) -> Bool {
        chatIDHeaderName = name
        return true
    }

    @discardableResult
    func setServerConfiguration(
        serverBaseURL: String, apiKey: String, customHeaders: [ServerHTTPHeader], chatIDHeaderName: String?
    ) -> Bool {
        let endpointChanged = MCPToolInfo.normalizedServerURL(self.serverBaseURL)
            != MCPToolInfo.normalizedServerURL(serverBaseURL)
        let headersChanged = !ServerHTTPHeader.hasSameValues(self.customHeaders, customHeaders)
        if endpointChanged || self.apiKey != apiKey || headersChanged
            || self.chatIDHeaderName?.lowercased() != chatIDHeaderName?.lowercased() {
            mcpAuthorizationScope = UUID().uuidString
        }
        self.serverBaseURL = serverBaseURL
        self.apiKey = apiKey
        self.customHeaders = customHeaders
        self.chatIDHeaderName = chatIDHeaderName
        return true
    }
}

extension MockSettingsManager {
    func getEnabledMCPToolIds() -> [String] {
        enabledMCPToolIds
    }

    func getIsBuiltInToolEnabled(_ tool: BuiltInTool) -> Bool {
        !disabledBuiltInTools.contains(tool)
    }

    func setIsBuiltInToolEnabled(_ value: Bool, for tool: BuiltInTool) {
        if value {
            disabledBuiltInTools.remove(tool)
        } else {
            disabledBuiltInTools.insert(tool)
        }
    }

    func getBuiltInToolPermission(for tool: BuiltInTool) -> MCPToolPermission {
        let key = tool.permissionStorageKey
        return getMCPToolPermissionRawValue(for: key).flatMap(MCPToolPermission.init(rawValue:)) ?? tool.defaultPermission
    }

    func setBuiltInToolPermission(_ permission: MCPToolPermission, for tool: BuiltInTool) {
        setMCPToolPermissionRawValue(permission.rawValue, for: tool.permissionStorageKey)
    }

    func getDesktopCodingWorkspacePath() -> String? {
        desktopCodingWorkspacePath
    }

    func setDesktopCodingWorkspacePath(_ path: String?) {
        desktopCodingWorkspacePath = path
    }

    func setEnabledMCPToolIds(_ ids: [String]) {
        enabledMCPToolWriteCount += 1
        enabledMCPToolIds = ids
    }

    func getPersonalMCPServers() -> [MCPServerConfiguration] {
        personalMCPServers
    }

    func setPersonalMCPServers(_ servers: [MCPServerConfiguration]) {
        personalMCPServers = servers.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    func getPersonalMCPServerOAuthMetadata(serverId: String) -> MCPServerOAuthMetadata? {
        personalMCPServerOAuthMetadata[serverId]
    }

    func setPersonalMCPServerOAuthMetadata(
        _ metadata: MCPServerOAuthMetadata?, serverId: String
    ) {
        personalMCPServerOAuthMetadata[serverId] = metadata
    }

    func getMCPToolPermissionRawValue(for key: String) -> String? {
        mcpToolPermissions[key]?.rawValue
    }

    func setMCPToolPermissionRawValue(_ value: String, for key: String) {
        mcpToolPermissions[key] = MCPToolPermission(rawValue: value)
    }

    func setMCPToolPermissionRawValues(_ value: String, for keys: [String]) {
        mcpPermissionBatchWriteCount += 1
        for key in Set(keys) {
            mcpToolPermissions[key] = MCPToolPermission(rawValue: value)
        }
    }

    func getMCPToolConfigurationKey(for toolId: String) -> String? {
        mcpToolConfigurationKeys[toolId]
    }

    func setMCPToolConfigurationKey(_ key: String, for toolId: String) {
        mcpToolConfigurationKeys[toolId] = key
    }

    func replaceMCPToolConfigurationKeys(_ keys: [String: String]) {
        mcpToolConfigurationKeys = keys
    }

    func beginMCPToolDiscovery() -> Int {
        mcpDiscoverySequence += 1
        return mcpDiscoverySequence
    }

    func getPublishedMCPToolDiscoveryRevision() -> Int {
        publishedMCPDiscoverySequence
    }

    func getFailedMCPServerIds() -> Set<String> {
        publishedFailedMCPServerIds
    }

    func getIsMCPDiscoveryFailed() -> Bool {
        mcpDiscoveryFailed
    }

    func publishMCPToolDiscoveryFailure(revision: Int) -> Bool {
        guard revision > publishedMCPDiscoverySequence else { return false }
        publishedMCPDiscoverySequence = revision
        mcpDiscoveryFailed = true
        return true
    }

    func publishMCPToolDiscovery(
        revision: Int,
        configurationKeys: [String: String],
        enabledToolIds: [String],
        servers: [MCPServerInfo],
        failedServerIds: Set<String>
    ) -> Bool {
        guard revision > publishedMCPDiscoverySequence else { return false }
        let publication = MCPToolDiscoveryPublication.merging(
            existingConfigurationKeys: mcpToolConfigurationKeys,
            existingEnabledToolIds: enabledMCPToolIds,
            discoveredConfigurationKeys: configurationKeys,
            discoveredEnabledToolIds: enabledToolIds,
            serverState: MCPDiscoveryServerState(servers: servers, failedServerIds: failedServerIds)
        )
        mcpToolConfigurationKeys = publication.configurationKeys
        enabledMCPToolIds = publication.enabledToolIds
        publishedMCPDiscoverySequence = revision
        publishedFailedMCPServerIds = failedServerIds
        mcpDiscoveryFailed = false
        return true
    }

    func getIsMemoryCloudSyncEnabled() -> Bool { memoryCloudSyncEnabled }
    func setIsMemoryCloudSyncEnabled(_ value: Bool) { memoryCloudSyncEnabled = value }
    func getMemoryCloudNamespace() -> String { memoryCloudNamespace }
    func setMemoryCloudNamespace(_ value: String) { memoryCloudNamespace = value }

    func getEnabledSkillIds() -> [String] {
        enabledSkillIds
    }

    func setEnabledSkillIds(_ ids: [String]) {
        enabledSkillWriteCount += 1
        enabledSkillIds = ids
    }
}

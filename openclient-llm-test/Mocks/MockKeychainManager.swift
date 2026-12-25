//
//  MockKeychainManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Safety: Only used within serialized @MainActor test methods.
final class MockKeychainManager: KeychainManagerProtocol, @unchecked Sendable {
    // MARK: - Properties

    var serverBaseURL: String = ""
    var apiKey: String = ""
    var customHeaders: [ServerHTTPHeader] = []
    var chatIDHeaderName: String?
    var memoryCloudSyncEnabled: Bool = false
    var memoryCloudNamespace: String = ""
    var mcpAuthorizationScope: String?
    var speechServerAPIKey = ""
    var persistsSpeechServerAPIKey = true
    var persistsMCPAuthorizationScope = true
    var persistsServerConfiguration = true
    var persistsA2AAgentCredentials = true
    var persistsA2AAgentOIDCCredentials = true
    var failsA2AAgentCredentialReads = false
    var failsA2AAgentOIDCCredentialReads = false
    var mcpAuthorizationScopeWriteCount = 0
    var deleteAllCalled: Bool = false
    var deleteLegacyKagentCredentialsCallCount = 0
    var mcpServerBearerTokens: [String: String] = [:]
    var mcpServerOAuthCredentials: [String: MCPServerOAuthCredentials] = [:]
    var mcpServerOAuthClients: [String: MCPServerOAuthClient] = [:]
    var a2aAgentCredentials: [String: A2AAgentCredential] = [:]
    var a2aAgentOIDCCredentials: [String: A2AAgentOIDCCredentials] = [:]

    // MARK: - Public

    func getServerBaseURL() -> String {
        serverBaseURL
    }

    func setServerBaseURL(_ value: String) {
        serverBaseURL = value
    }

    func getAPIKey() -> String {
        apiKey
    }

    func setAPIKey(_ value: String) {
        apiKey = value
    }

    func getCustomHeaders() -> [ServerHTTPHeader] { customHeaders }
    func getChatIDHeaderName() -> String? { chatIDHeaderName }

    @discardableResult
    func setServerConfiguration(
        serverBaseURL: String, apiKey: String, customHeaders: [ServerHTTPHeader], chatIDHeaderName: String?
    ) -> Bool {
        guard persistsServerConfiguration else { return false }
        if MCPToolInfo.normalizedServerURL(self.serverBaseURL) != MCPToolInfo.normalizedServerURL(serverBaseURL) {
            memoryCloudSyncEnabled = false
            memoryCloudNamespace = ""
        }
        self.serverBaseURL = serverBaseURL
        self.apiKey = apiKey
        self.customHeaders = customHeaders
        self.chatIDHeaderName = chatIDHeaderName
        return true
    }

    func getIsMemoryCloudSyncEnabled() -> Bool { memoryCloudSyncEnabled }

    func setIsMemoryCloudSyncEnabled(_ value: Bool) { memoryCloudSyncEnabled = value }

    func getMemoryCloudNamespace() -> String { memoryCloudNamespace }

    func setMemoryCloudNamespace(_ value: String) { memoryCloudNamespace = value }

    func getMCPAuthorizationScope() -> String? {
        mcpAuthorizationScope
    }

    @discardableResult
    func setMCPAuthorizationScope(_ value: String) -> Bool {
        mcpAuthorizationScopeWriteCount += 1
        guard persistsMCPAuthorizationScope else { return false }
        mcpAuthorizationScope = value
        return true
    }

    func getSpeechServerAPIKey() -> String {
        speechServerAPIKey
    }

    @discardableResult
    func setSpeechServerAPIKey(_ value: String) -> Bool {
        guard persistsSpeechServerAPIKey else { return false }
        speechServerAPIKey = value
        return true
    }

    func getMCPServerBearerToken(serverId: String) -> String? {
        mcpServerBearerTokens[serverId]
    }

    @discardableResult
    func setMCPServerBearerToken(_ value: String, serverId: String) -> Bool {
        mcpServerBearerTokens[serverId] = value
        return true
    }

    func deleteMCPServerBearerToken(serverId: String) {
        mcpServerBearerTokens.removeValue(forKey: serverId)
    }

    func getMCPServerOAuthCredentials(serverId: String) -> MCPServerOAuthCredentials? {
        mcpServerOAuthCredentials[serverId]
    }

    @discardableResult
    func setMCPServerOAuthCredentials(
        accessToken: String, refreshToken: String?, serverId: String
    ) -> Bool {
        mcpServerOAuthCredentials[serverId] = MCPServerOAuthCredentials(
            accessToken: accessToken, refreshToken: refreshToken
        )
        return true
    }

    func deleteMCPServerOAuthCredentials(serverId: String) {
        mcpServerOAuthCredentials.removeValue(forKey: serverId)
    }

    func getMCPServerOAuthClient(serverId: String) -> MCPServerOAuthClient? {
        mcpServerOAuthClients[serverId]
    }

    @discardableResult
    func setMCPServerOAuthClient(clientID: String, clientSecret: String?, serverId: String) -> Bool {
        mcpServerOAuthClients[serverId] = MCPServerOAuthClient(
            clientID: clientID, clientSecret: clientSecret
        )
        return true
    }

    func deleteMCPServerOAuthClient(serverId: String) {
        mcpServerOAuthClients.removeValue(forKey: serverId)
    }

    func readA2AAgentCredential(agentID: String) -> KeychainRead<A2AAgentCredential> {
        if failsA2AAgentCredentialReads { return .failed }
        guard let credential = a2aAgentCredentials[agentID] else { return .notFound }
        return .found(credential)
    }

    @discardableResult
    func setA2AAgentCredential(_ credential: A2AAgentCredential, agentID: String) -> Bool {
        guard persistsA2AAgentCredentials else { return false }
        a2aAgentCredentials[agentID] = credential
        return true
    }

    func deleteA2AAgentCredential(agentID: String) {
        a2aAgentCredentials.removeValue(forKey: agentID)
    }

    func readA2AAgentOIDCCredentials(agentID: String) -> KeychainRead<A2AAgentOIDCCredentials> {
        if failsA2AAgentOIDCCredentialReads { return .failed }
        guard let credentials = a2aAgentOIDCCredentials[agentID] else { return .notFound }
        return .found(credentials)
    }

    @discardableResult
    func setA2AAgentOIDCCredentials(_ credential: A2AAgentOIDCCredentials, agentID: String) -> Bool {
        guard persistsA2AAgentOIDCCredentials else { return false }
        a2aAgentOIDCCredentials[agentID] = credential
        return true
    }

    func deleteA2AAgentOIDCCredentials(agentID: String) {
        a2aAgentOIDCCredentials.removeValue(forKey: agentID)
    }

    func deleteLegacyKagentCredentials() {
        deleteLegacyKagentCredentialsCallCount += 1
    }

    func deleteAll() {
        serverBaseURL = ""
        apiKey = ""
        customHeaders = []
        chatIDHeaderName = nil
        memoryCloudSyncEnabled = false
        memoryCloudNamespace = ""
        mcpAuthorizationScope = nil
        mcpAuthorizationScopeWriteCount = 0
        speechServerAPIKey = ""
        mcpServerBearerTokens = [:]
        mcpServerOAuthCredentials = [:]
        mcpServerOAuthClients = [:]
        a2aAgentCredentials = [:]
        a2aAgentOIDCCredentials = [:]
        deleteAllCalled = true
    }
}

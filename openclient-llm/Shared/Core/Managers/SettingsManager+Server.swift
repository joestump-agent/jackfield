//
//  SettingsManager+Server.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 02/11/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension SettingsManager {
    func getServerBaseURL() -> String {
        keychainManager.getServerBaseURL()
    }

    func setServerBaseURL(_ value: String) {
        _ = setServerConfiguration(serverBaseURL: value, apiKey: keychainManager.getAPIKey())
    }

    func getAPIKey() -> String {
        keychainManager.getAPIKey()
    }

    func setAPIKey(_ value: String) {
        _ = setServerConfiguration(serverBaseURL: keychainManager.getServerBaseURL(), apiKey: value)
    }

    func getCustomHeaders() -> [ServerHTTPHeader] {
        keychainManager.getCustomHeaders()
    }

    func getChatIDHeaderName() -> String? {
        keychainManager.getChatIDHeaderName()
    }

    func getIsMemoryCloudSyncEnabled() -> Bool {
        keychainManager.getIsMemoryCloudSyncEnabled()
    }

    func setIsMemoryCloudSyncEnabled(_ value: Bool) {
        keychainManager.setIsMemoryCloudSyncEnabled(value)
    }

    func getMemoryCloudNamespace() -> String {
        keychainManager.getMemoryCloudNamespace()
    }

    func setMemoryCloudNamespace(_ value: String) {
        keychainManager.setMemoryCloudNamespace(value)
    }

    @discardableResult
    func setChatIDHeaderName(_ name: String?) -> Bool {
        guard keychainManager.getChatIDHeaderName()?.lowercased() != name?.lowercased() else { return true }
        let didSave = keychainManager.setServerConfiguration(
            serverBaseURL: keychainManager.getServerBaseURL(),
            apiKey: keychainManager.getAPIKey(),
            customHeaders: keychainManager.getCustomHeaders(),
            chatIDHeaderName: name
        )
        if didSave {
            NotificationCenter.default.post(name: .serverConfigurationDidChange, object: nil)
        }
        return didSave
    }

    @discardableResult
    func setServerConfiguration(
        serverBaseURL: String, apiKey: String, customHeaders: [ServerHTTPHeader], chatIDHeaderName: String?
    ) -> Bool {
        guard ServerHTTPHeader.validationError(in: customHeaders, chatIDHeaderName: chatIDHeaderName) == nil else {
            return false
        }
        let previousURL = keychainManager.getServerBaseURL()
        let previousAPIKey = keychainManager.getAPIKey()
        let previousHeaders = keychainManager.getCustomHeaders()
        let previousChatIDHeaderName = keychainManager.getChatIDHeaderName()
        let endpointChanged = MCPToolInfo.normalizedServerURL(previousURL)
            != MCPToolInfo.normalizedServerURL(serverBaseURL)
        let credentialsChanged = previousAPIKey != apiKey
            || !ServerHTTPHeader.hasSameValues(previousHeaders, customHeaders)
            || previousChatIDHeaderName?.lowercased() != chatIDHeaderName?.lowercased()

        guard endpointChanged || credentialsChanged else {
            guard previousURL != serverBaseURL || previousHeaders != customHeaders
                    || previousChatIDHeaderName != chatIDHeaderName else { return true }
            let didSave = keychainManager.setServerConfiguration(
                serverBaseURL: serverBaseURL, apiKey: apiKey,
                customHeaders: customHeaders, chatIDHeaderName: chatIDHeaderName
            )
            if didSave {
                NotificationCenter.default.post(name: .serverConfigurationDidChange, object: nil)
            }
            return didSave
        }
        guard rotateMCPAuthorizationScope() else { return false }
        _ = updateMCPToolConfigurationKeys([:])
        let didSave = keychainManager.setServerConfiguration(
            serverBaseURL: serverBaseURL, apiKey: apiKey,
            customHeaders: customHeaders, chatIDHeaderName: chatIDHeaderName
        )
        NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
        if didSave {
            NotificationCenter.default.post(name: .serverConfigurationDidChange, object: nil)
        }
        return didSave
    }

    func getMCPAuthorizationScope() -> String {
        if let scope = keychainManager.getMCPAuthorizationScope() { return scope }
        let scope = UUID().uuidString
        guard keychainManager.setMCPAuthorizationScope(scope),
              keychainManager.getMCPAuthorizationScope() == scope else { return "" }
        return scope
    }

    func rotateMCPAuthorizationScope() -> Bool {
        let scope = UUID().uuidString
        return keychainManager.setMCPAuthorizationScope(scope)
            && keychainManager.getMCPAuthorizationScope() == scope
    }
}

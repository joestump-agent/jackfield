//
//  SettingsManager+MCPToolSettings.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - MCP settings

extension SettingsManager {
    func getEnabledMCPToolIds() -> [String] {
        defaults.stringArray(forKey: Keys.enabledMCPToolIds) ?? []
    }

    func setEnabledMCPToolIds(_ ids: [String]) {
        guard updateEnabledMCPToolIds(ids) else { return }
        NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
    }

    func getMCPToolPermissionRawValue(for key: String) -> String? {
        defaults.string(forKey: Keys.mcpToolPermissionPrefix + key)
    }

    func setMCPToolPermissionRawValue(_ value: String, for key: String) {
        setMCPToolPermissionRawValues(value, for: [key])
    }

    func setMCPToolPermissionRawValues(_ value: String, for keys: [String]) {
        let changedKeys = Set(keys).filter {
            defaults.string(forKey: Keys.mcpToolPermissionPrefix + $0) != value
        }
        guard !changedKeys.isEmpty else { return }
        for key in changedKeys {
            defaults.set(value, forKey: Keys.mcpToolPermissionPrefix + key)
        }
        NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
    }

    func getMCPToolConfigurationKey(for toolId: String) -> String? {
        defaults.string(forKey: Keys.mcpToolConfigurationPrefix + toolId)
    }

    func setMCPToolConfigurationKey(_ key: String, for toolId: String) {
        let storageKey = Keys.mcpToolConfigurationPrefix + toolId
        guard defaults.string(forKey: storageKey) != key else { return }
        defaults.set(key, forKey: storageKey)
        NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
    }

    func replaceMCPToolConfigurationKeys(_ keys: [String: String]) {
        guard updateMCPToolConfigurationKeys(keys) else { return }
        NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
    }

    func beginMCPToolDiscovery() -> Int {
        let currentRevision = max(
            defaults.integer(forKey: Keys.mcpDiscoverySequence),
            defaults.integer(forKey: Keys.publishedMCPDiscoverySequence)
        )
        let revision = currentRevision + 1
        defaults.set(revision, forKey: Keys.mcpDiscoverySequence)
        return revision
    }

    func getPublishedMCPToolDiscoveryRevision() -> Int {
        defaults.integer(forKey: Keys.publishedMCPDiscoverySequence)
    }

    func getFailedMCPServerIds() -> Set<String> {
        Set(defaults.stringArray(forKey: Keys.failedMCPServerIds) ?? [])
    }

    func getIsMCPDiscoveryFailed() -> Bool {
        defaults.bool(forKey: Keys.mcpDiscoveryFailed)
    }

    func publishMCPToolDiscoveryFailure(revision: Int) -> Bool {
        let publishedRevision = defaults.integer(forKey: Keys.publishedMCPDiscoverySequence)
        guard revision > publishedRevision else { return false }
        let failureChanged = !defaults.bool(forKey: Keys.mcpDiscoveryFailed)
        defaults.set(true, forKey: Keys.mcpDiscoveryFailed)
        defaults.set(revision, forKey: Keys.publishedMCPDiscoverySequence)
        if failureChanged {
            NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
        }
        return true
    }

    func publishMCPToolDiscovery(
        revision: Int,
        configurationKeys: [String: String],
        enabledToolIds: [String],
        servers: [MCPServerInfo],
        failedServerIds: Set<String>
    ) -> Bool {
        let publishedRevision = defaults.integer(forKey: Keys.publishedMCPDiscoverySequence)
        guard revision > publishedRevision else { return false }
        let publication = MCPToolDiscoveryPublication.merging(
            existingConfigurationKeys: currentMCPToolConfigurationKeys(),
            existingEnabledToolIds: getEnabledMCPToolIds(),
            discoveredConfigurationKeys: configurationKeys,
            discoveredEnabledToolIds: enabledToolIds,
            serverState: MCPDiscoveryServerState(servers: servers, failedServerIds: failedServerIds)
        )
        let configurationChanged = updateMCPToolConfigurationKeys(publication.configurationKeys)
        let enabledToolsChanged = updateEnabledMCPToolIds(publication.enabledToolIds)
        let previousFailedServerIds = getFailedMCPServerIds()
        let failedServersChanged = previousFailedServerIds != failedServerIds
            || defaults.bool(forKey: Keys.mcpDiscoveryFailed)
        defaults.set(failedServerIds.sorted(), forKey: Keys.failedMCPServerIds)
        defaults.set(false, forKey: Keys.mcpDiscoveryFailed)
        defaults.set(revision, forKey: Keys.publishedMCPDiscoverySequence)
        if configurationChanged || enabledToolsChanged || failedServersChanged {
            NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
        }
        return true
    }
}

// MARK: - Helpers

extension SettingsManager {
    private func currentMCPToolConfigurationKeys() -> [String: String] {
        defaults.dictionaryRepresentation().reduce(into: [String: String]()) { result, entry in
            guard entry.key.hasPrefix(Keys.mcpToolConfigurationPrefix),
                  let value = entry.value as? String else { return }
            let toolId = String(entry.key.dropFirst(Keys.mcpToolConfigurationPrefix.count))
            result[toolId] = value
        }
    }

    private func updateEnabledMCPToolIds(_ ids: [String]) -> Bool {
        guard Set(getEnabledMCPToolIds()) != Set(ids) else { return false }
        defaults.set(ids.sorted(), forKey: Keys.enabledMCPToolIds)
        return true
    }

    func updateMCPToolConfigurationKeys(_ keys: [String: String]) -> Bool {
        let existingStorageKeys = defaults.dictionaryRepresentation().keys.filter {
            $0.hasPrefix(Keys.mcpToolConfigurationPrefix)
        }
        let desiredStorageKeys = Set(keys.keys.map { Keys.mcpToolConfigurationPrefix + $0 })
        var didChange = false

        for storageKey in existingStorageKeys where !desiredStorageKeys.contains(storageKey) {
            defaults.removeObject(forKey: storageKey)
            didChange = true
        }
        for (toolId, key) in keys {
            let storageKey = Keys.mcpToolConfigurationPrefix + toolId
            guard defaults.string(forKey: storageKey) != key else { continue }
            defaults.set(key, forKey: storageKey)
            didChange = true
        }
        return didChange
    }

    func migrateToKeychain() {
        let legacyURL = defaults.string(forKey: LegacyKeys.serverBaseURL)
        let legacyKey = defaults.string(forKey: LegacyKeys.apiKey)
        guard legacyURL != nil || legacyKey != nil else { return }
        let baseURL = legacyURL ?? keychainManager.getServerBaseURL()
        let apiKey = legacyKey ?? keychainManager.getAPIKey()
        let didMigrate = keychainManager.setServerConfiguration(serverBaseURL: baseURL, apiKey: apiKey)
        guard didMigrate else { return }
        defaults.removeObject(forKey: LegacyKeys.serverBaseURL)
        defaults.removeObject(forKey: LegacyKeys.apiKey)
    }
}

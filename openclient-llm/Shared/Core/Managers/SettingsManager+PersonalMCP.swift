//
//  SettingsManager+PersonalMCP.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension SettingsManager {
    func getPersonalMCPServers() -> [MCPServerConfiguration] {
        guard let data = defaults.data(forKey: Keys.personalMCPServers),
              let servers = try? JSONDecoder().decode([MCPServerConfiguration].self, from: data) else {
            return []
        }
        return servers
    }

    func setPersonalMCPServers(_ servers: [MCPServerConfiguration]) {
        let sorted = servers.sorted { $0.id.uuidString < $1.id.uuidString }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(sorted),
              defaults.data(forKey: Keys.personalMCPServers) != data else { return }
        defaults.set(data, forKey: Keys.personalMCPServers)
        NotificationCenter.default.post(name: .personalMCPConfigurationsDidChange, object: nil)
        NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
    }

    func getPersonalMCPServerOAuthMetadata(serverId: String) -> MCPServerOAuthMetadata? {
        guard let data = defaults.data(forKey: Keys.personalMCPServerOAuthPrefix + serverId),
              let metadata = try? JSONDecoder().decode(MCPServerOAuthMetadata.self, from: data) else {
            return nil
        }
        return metadata
    }

    func setPersonalMCPServerOAuthMetadata(_ metadata: MCPServerOAuthMetadata?, serverId: String) {
        let storageKey = Keys.personalMCPServerOAuthPrefix + serverId
        guard let metadata else {
            guard defaults.object(forKey: storageKey) != nil else { return }
            defaults.removeObject(forKey: storageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(metadata) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

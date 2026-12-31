//
//  MCPToolPermissionKeys.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Builds the permission keys of one pass over the MCP tools. It reads the personal servers, the
/// server URL and the authorization scope once, whatever the number of tools, so make a new one
/// for each pass and never keep it.
struct MCPToolPermissionKeys {
    private let personalServerURLs: [String: String]
    private let serverBaseURL: String
    private let authorizationScope: String

    init(settingsManager: SettingsManagerProtocol) {
        personalServerURLs = Dictionary(
            settingsManager.getPersonalMCPServers().map { ($0.id.uuidString, $0.url) },
            uniquingKeysWith: { first, _ in first }
        )
        serverBaseURL = settingsManager.getServerBaseURL()
        authorizationScope = settingsManager.getMCPAuthorizationScope()
    }

    func key(for tool: MCPToolInfo) -> String {
        guard let personalServerURL = personalServerURLs[tool.serverId] else {
            return tool.permissionKey(serverBaseURL: serverBaseURL, authorizationScope: authorizationScope)
        }
        return tool.permissionKey(
            serverBaseURL: personalServerURL, authorizationScope: "personal.\(tool.serverId)"
        )
    }
}

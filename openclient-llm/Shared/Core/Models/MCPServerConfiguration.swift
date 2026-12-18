//
//  MCPServerConfiguration.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - MCPServerTransport

nonisolated enum MCPServerTransport: String, CaseIterable, Codable, Hashable, Sendable {
    case auto
    case streamableHTTP
    case legacySSE
}

extension MCPServerTransport {
    nonisolated var title: String {
        switch self {
        case .auto: String(localized: "Auto")
        case .streamableHTTP: String(localized: "Streamable HTTP")
        case .legacySSE: String(localized: "HTTP + SSE")
        }
    }

    nonisolated var detail: String {
        switch self {
        case .auto: String(localized: "Try Streamable HTTP first, then fall back to HTTP + SSE.")
        case .streamableHTTP: String(localized: "POST JSON-RPC with an SSE response stream and Mcp-Session-Id.")
        case .legacySSE: String(localized: "Legacy MCP transport using a GET SSE stream.")
        }
    }
}

// MARK: - MCPServerAuthType

nonisolated enum MCPServerAuthType: String, CaseIterable, Codable, Hashable, Sendable {
    case none
    case bearerToken
    case oauth
}

extension MCPServerAuthType {
    nonisolated var title: String {
        switch self {
        case .none: String(localized: "None")
        case .bearerToken: String(localized: "Bearer Token")
        case .oauth: String(localized: "OAuth")
        }
    }
}

// MARK: - MCPServerConfiguration

nonisolated struct MCPServerConfiguration: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var displayName: String
    var url: String
    var transport: MCPServerTransport
    var authType: MCPServerAuthType
    var updatedAt: Date
    var iconSource: MCPServerIconSource
    var iconName: String?

    init(
        id: UUID,
        displayName: String,
        url: String,
        transport: MCPServerTransport,
        authType: MCPServerAuthType,
        updatedAt: Date,
        iconSource: MCPServerIconSource = .automatic,
        iconName: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.url = url
        self.transport = transport
        self.authType = authType
        self.updatedAt = updatedAt
        self.iconSource = iconSource
        self.iconName = iconName
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        displayName = try container.decode(String.self, forKey: .displayName)
        url = try container.decode(String.self, forKey: .url)
        transport = try container.decode(MCPServerTransport.self, forKey: .transport)
        authType = try container.decode(MCPServerAuthType.self, forKey: .authType)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        let decodedIconSource = try container.decodeIfPresent(String.self, forKey: .iconSource)
        iconSource = decodedIconSource.flatMap(MCPServerIconSource.init(rawValue:)) ?? .automatic
        iconName = try container.decodeIfPresent(String.self, forKey: .iconName)
    }

    var iconReference: MCPServerIconReference? {
        MCPServerIconReference(source: iconSource, name: iconName ?? displayName)
    }

    var serverInfo: MCPServerInfo {
        MCPServerInfo(
            serverId: id.uuidString,
            serverName: displayName,
            description: url,
            allowedTools: nil,
            iconSource: iconSource,
            iconName: iconName
        )
    }

    static func validationError(url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return String(localized: "Enter the MCP server URL.")
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host?.isEmpty == false else {
            return String(localized: "The MCP server URL must be an http or https address.")
        }
        return nil
    }
}

// MARK: - OAuth storage models

nonisolated struct MCPServerOAuthCredentials: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
}

nonisolated struct MCPServerOAuthClient: Equatable, Sendable {
    let clientID: String
    let clientSecret: String?
}

nonisolated struct MCPServerOAuthMetadata: Codable, Equatable, Sendable {
    var authorizationEndpoint: String
    var tokenEndpoint: String
    var issuer: String?
    var accessTokenExpirationDate: Date?
}

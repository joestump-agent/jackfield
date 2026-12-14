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

    var serverInfo: MCPServerInfo {
        MCPServerInfo(
            serverId: id.uuidString,
            serverName: displayName,
            description: url,
            allowedTools: nil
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

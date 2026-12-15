//
//  DirectMCPRepository.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - DirectMCPSession

nonisolated struct DirectMCPSession: Equatable, Sendable {
    let sessionID: String?
    let protocolVersion: String?
}

// MARK: - DirectMCPSessionStore

actor DirectMCPSessionStore {
    var sessions: [String: DirectMCPSession] = [:]
    // `initialize` always uses id 1.
    private var lastRequestID = 1

    func session(serverId: String) -> DirectMCPSession? {
        sessions[serverId]
    }

    func setSession(_ session: DirectMCPSession?, serverId: String) {
        sessions[serverId] = session
    }

    func reset(serverId: String) {
        sessions.removeValue(forKey: serverId)
    }

    /// MCP forbids reusing a request id within a session, and parallel tool calls share one.
    func nextRequestID() -> Int {
        lastRequestID += 1
        return lastRequestID
    }
}

// MARK: - DirectMCPError

nonisolated enum DirectMCPError: LocalizedError, Sendable, Equatable {
    case serverNotFound
    case credentialsMissing
    case streamEndedWithoutResponse
    case untrustedEndpoint

    var errorDescription: String? {
        switch self {
        case .serverNotFound:
            String(localized: """
            The personal MCP server could not be found. Add it in Settings > Tools > MCP Servers and try again.
            """)
        case .credentialsMissing:
            String(localized: """
            The MCP server credentials are missing. Update them in Settings > Tools > MCP Servers before using \
            its tools.
            """)
        case .streamEndedWithoutResponse:
            String(localized: "The MCP server closed the connection before responding.")
        case .untrustedEndpoint:
            String(localized: "The MCP server announced a message endpoint on a different origin.")
        }
    }
}

// MARK: - DirectMCPCredentials

nonisolated enum DirectMCPCredentials: Sendable {
    case none
    case bearer(String)
    case oauth(accessToken: String, refreshToken: String?)
}

// MARK: - DirectMCPRepository

struct DirectMCPRepository: MCPRepositoryProtocol {
    // MARK: - Properties

    static let appVersion: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return version ?? "1.0"
    }()

    static let preferredProtocolVersion = "2025-06-18"

    let litellmRepository: MCPRepositoryProtocol
    let session: URLSession
    let settingsManager: SettingsManagerProtocol
    let keychainManager: KeychainManagerProtocol
    let sessionStore: DirectMCPSessionStore
    let mcpOAuthManager: MCPOAuthManager
    let timeoutInterval: TimeInterval

    // MARK: - Init

    init(
        litellmRepository: MCPRepositoryProtocol = MCPRepository(),
        session: URLSession = .shared,
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        keychainManager: KeychainManagerProtocol = KeychainManager(),
        sessionStore: DirectMCPSessionStore = DirectMCPSessionStore(),
        mcpOAuthManager: MCPOAuthManager = .shared,
        timeoutInterval: TimeInterval = 60
    ) {
        self.litellmRepository = litellmRepository
        self.session = session
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.sessionStore = sessionStore
        self.mcpOAuthManager = mcpOAuthManager
        self.timeoutInterval = timeoutInterval
    }

    // MARK: - MCPRepositoryProtocol

    func fetchServers() async throws -> [MCPServerInfo] {
        try await litellmRepository.fetchServers()
    }

    func fetchTools(serverId: String) async throws -> [MCPToolInfo] {
        guard let configuration = personalConfiguration(serverId: serverId) else {
            return try await litellmRepository.fetchTools(serverId: serverId)
        }
        let credentials = try resolveCredentials(configuration: configuration)
        return try await toolsForTransport(
            configuration: configuration, credentials: credentials
        )
    }

    func tools(
        for configuration: MCPServerConfiguration,
        bearerTokenOverride: String? = nil
    ) async throws -> [MCPToolInfo] {
        let credentials = try resolveCredentials(
            configuration: configuration, bearerTokenOverride: bearerTokenOverride
        )
        return try await toolsForTransport(
            configuration: configuration, credentials: credentials
        )
    }

    func toolsForTransport(
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials
    ) async throws -> [MCPToolInfo] {
        switch configuration.transport {
        case .legacySSE:
            return try await listToolsLegacySSE(
                configuration: configuration, credentials: credentials
            )
        case .streamableHTTP:
            return try await listToolsStreamable(
                configuration: configuration, credentials: credentials
            )
        case .auto:
            do {
                return try await listToolsStreamable(
                    configuration: configuration, credentials: credentials
                )
            } catch let error as APIError {
                if case .httpError(405) = error {
                    return try await listToolsLegacySSE(
                        configuration: configuration, credentials: credentials
                    )
                }
                throw error
            }
        }
    }

    func executeTool(serverId: String, toolName: String, arguments: String) async throws -> String {
        guard let configuration = personalConfiguration(serverId: serverId) else {
            return try await litellmRepository.executeTool(
                serverId: serverId, toolName: toolName, arguments: arguments
            )
        }
        let credentials = try resolveCredentials(configuration: configuration)
        switch configuration.transport {
        case .legacySSE:
            return try await callToolLegacySSE(
                configuration: configuration, credentials: credentials,
                toolName: toolName, arguments: arguments
            )
        case .streamableHTTP:
            return try await callToolStreamable(
                configuration: configuration, credentials: credentials,
                toolName: toolName, arguments: arguments
            )
        case .auto:
            do {
                return try await callToolStreamable(
                    configuration: configuration, credentials: credentials,
                    toolName: toolName, arguments: arguments
                )
            } catch let error as APIError {
                if case .httpError(405) = error {
                    return try await callToolLegacySSE(
                        configuration: configuration, credentials: credentials,
                        toolName: toolName, arguments: arguments
                    )
                }
                throw error
            }
        }
    }

    // MARK: - Private

    func personalConfiguration(serverId: String) -> MCPServerConfiguration? {
        settingsManager.getPersonalMCPServers().first { $0.id.uuidString == serverId }
    }
}

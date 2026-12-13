//
//  DirectMCPRepository+Protocol
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension DirectMCPRepository {
    func initializeParams() -> [String: MCPCallValue] {
        [
            "protocolVersion": .string(Self.preferredProtocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object([
                "name": .string("openclient-llm"),
                "version": .string(Self.appVersion)
            ])
        ]
    }

    func resolveCredentials(
        configuration: MCPServerConfiguration,
        bearerTokenOverride: String? = nil
    ) throws -> DirectMCPCredentials {
        switch configuration.authType {
        case .none:
            return .none
        case .bearerToken:
            if let bearerTokenOverride, !bearerTokenOverride.isEmpty {
                return .bearer(bearerTokenOverride)
            }
            guard let token = keychainManager.getMCPServerBearerToken(serverId: configuration.id.uuidString),
                  !token.isEmpty else {
                throw DirectMCPError.credentialsMissing
            }
            return .bearer(token)
        case .oauth:
            guard let credentials = keychainManager.getMCPServerOAuthCredentials(
                serverId: configuration.id.uuidString
            ), !credentials.accessToken.isEmpty else {
                throw DirectMCPError.credentialsMissing
            }
            return .oauth(accessToken: credentials.accessToken, refreshToken: credentials.refreshToken)
        }
    }

    func apply(credentials: DirectMCPCredentials, to request: inout URLRequest) {
        switch credentials {
        case .none:
            break
        case .bearer(let token):
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        case .oauth(let accessToken, _):
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
    }

    func validatedURL(_ value: String) throws -> URL {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host?.isEmpty == false else {
            throw APIError.invalidURL
        }
        return url
    }

    func decodeEnvelope<Result: Decodable & Sendable>(
        _ type: Result.Type,
        from payload: Data
    ) throws -> MCPJSONRPCEnvelope<Result> {
        do {
            return try JSONDecoder().decode(MCPJSONRPCEnvelope<Result>.self, from: payload)
        } catch {
            throw APIError.decodingError
        }
    }

    static func matchesEnvelopeID(_ payload: Data, id: Int) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let payloadID = object["id"] as? Int else { return false }
        return payloadID == id
    }

    func parseArguments(_ arguments: String) throws -> [String: MCPCallValue] {
        guard let data = arguments.data(using: .utf8),
              let dict = try? JSONDecoder().decode([String: MCPCallValue].self, from: data) else {
            throw APIError.invalidRequest(String(localized: "The MCP tool arguments are not valid JSON."))
        }
        return dict
    }

    /// Refreshes rejected OAuth credentials. Signing in again needs the user, so it only happens from Settings.
    func recoverOAuthCredentials(
        configuration: MCPServerConfiguration,
        current: DirectMCPCredentials
    ) async throws -> DirectMCPCredentials {
        guard case .oauth(let accessToken, _) = current else { throw APIError.unauthorized }
        let refreshed = try await mcpOAuthManager.refresh(
            server: configuration, rejectedAccessToken: accessToken
        )
        return .oauth(accessToken: refreshed.accessToken, refreshToken: refreshed.refreshToken)
    }
}

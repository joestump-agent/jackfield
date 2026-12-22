//
//  A2AAgentOIDCAuthManager.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import Foundation

@MainActor
final class A2AAgentOIDCAuthManager {
    nonisolated static let redirectURL = URL(string: "jackfield://a2a-oauth-callback") ?? URL(fileURLWithPath: "/")
    /// The single native-app OAuth client every agent signs in as. There is no per-agent client
    /// registration; the client is the app itself.
    nonisolated static let clientID = "jackfield"
    /// The scopes requested when a card's security requirement named none.
    nonisolated static let defaultScopes = ["openid", "profile", "email", "offline_access"]
    nonisolated static let refreshSkew: TimeInterval = 60
    private let agent: A2AAgentRecord
    private let settingsManager: SettingsManagerProtocol
    private let keychainManager: KeychainManagerProtocol
    private let oidcManager: AppAuthOIDCManager
    private let discovery: any A2AOIDCDiscovering
    private var refreshTask: Task<String, Error>?

    init(
        agent: A2AAgentRecord,
        settingsManager: SettingsManagerProtocol,
        keychainManager: KeychainManagerProtocol,
        discovery: any A2AOIDCDiscovering = A2AOIDCDiscovery(),
        presentationProvider: any AppAuthOIDCPresentationProviding = DefaultAppAuthOIDCPresentationProvider()
    ) {
        self.agent = agent
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.discovery = discovery
        oidcManager = AppAuthOIDCManager(
            redirectURL: Self.redirectURL,
            errorMapper: A2AAgentAppAuthErrorMapper(),
            presentationProvider: presentationProvider
        )
    }

    /// The scopes to request: those the card's security requirement asked for, with `openid`
    /// ensured, falling back to the defaults when the card named none.
    private func requestedScopes() -> [String] {
        var scopes = agent.scopes.isEmpty ? Self.defaultScopes : agent.scopes
        if !scopes.contains("openid") { scopes.insert("openid", at: 0) }
        return scopes
    }

    /// Completes the sign-in this manager started when the browser returns to the redirect URI.
    /// Returns whether this manager's pending flow matched the callback.
    func handleCallbackURL(_ url: URL) -> Bool {
        oidcManager.handleCallbackURL(url)
    }

    func signIn() async throws {
        let discoveryURL = try issuer()
        let configuration = try await discovery.discoverConfiguration(discoveryURL: discoveryURL)
        settingsManager.setA2AAgentOAuthMetadata(A2AAgentOAuthMetadata(
            issuer: configuration.issuer.absoluteString,
            authorizationEndpoint: configuration.authorizationEndpoint.absoluteString,
            tokenEndpoint: configuration.tokenEndpoint.absoluteString,
            revocationEndpoint: configuration.revocationEndpoint?.absoluteString
        ), agentID: agent.id)
        let tokens = try await oidcManager.authorize(AppAuthOIDCAuthorizationRequest(
            authorizationEndpoint: configuration.authorizationEndpoint,
            tokenEndpoint: configuration.tokenEndpoint,
            issuer: configuration.issuer,
            clientID: Self.clientID,
            redirectURL: Self.redirectURL,
            scopes: requestedScopes()
        ))
        _ = keychainManager.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            expirationDate: tokens.expirationDate,
            origin: origin(),
            issuer: configuration.issuer.absoluteString
        ), agentID: agent.id)
    }

    /// Revokes the agent's OIDC tokens (RFC 7009) while its records are still stored, so a delete
    /// that removes the agent does not leave a live refresh token at the authorization server.
    func revokeTokens() async {
        guard let credentials = keychainManager.getA2AAgentOIDCCredentials(agentID: agent.id),
              let metadata = settingsManager.getA2AAgentOAuthMetadata(agentID: agent.id),
              let revocationEndpoint = metadata.revocationEndpoint.flatMap(URL.init(string:)) else { return }
        let token = credentials.refreshToken ?? credentials.accessToken
        guard !token.isEmpty else { return }
        await AppAuthOIDCManager.revoke(
            endpoint: revocationEndpoint, clientID: Self.clientID, refreshToken: token
        )
    }

    func validAccessToken() async throws -> String {
        guard let credentials = keychainManager.getA2AAgentOIDCCredentials(agentID: agent.id),
              credentials.origin == origin() else {
            throw A2AError.authenticationRequired
        }
        if let expirationDate = credentials.expirationDate,
           expirationDate.timeIntervalSinceNow <= Self.refreshSkew {
            return try await refresh(credentials)
        }
        return credentials.accessToken
    }

    private func refresh(_ credentials: A2AAgentOIDCCredentials) async throws -> String {
        if let refreshTask { return try await refreshTask.value }
        guard let refreshToken = credentials.refreshToken,
              let metadata = settingsManager.getA2AAgentOAuthMetadata(agentID: agent.id),
              let issuer = URL(string: metadata.issuer),
              let authorizationEndpoint = URL(string: metadata.authorizationEndpoint),
              let tokenEndpoint = URL(string: metadata.tokenEndpoint) else {
            throw A2AError.authenticationRequired
        }
        // Capture the collaborators as values so the exchange completes even when a delete removes
        // the manager mid-refresh; the task then no longer retains the manager.
        let oidc = oidcManager
        let keychain = keychainManager
        let settings = settingsManager
        let agentID = agent.id
        let agentOrigin = origin()
        let issuerString = metadata.issuer
        let task = Task {
            let tokens = try await oidc.refresh(
                authorizationEndpoint: authorizationEndpoint,
                tokenEndpoint: tokenEndpoint,
                issuer: issuer,
                clientID: Self.clientID,
                refreshToken: refreshToken
            )
            // A delete that landed while the exchange was in flight already removed the agent's
            // Keychain entry; re-storing would leave a refresh token behind, so only write while
            // the agent is still on the device.
            if settings.getA2AAgents().contains(where: { $0.id == agentID }) {
                _ = keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
                    accessToken: tokens.accessToken,
                    refreshToken: tokens.refreshToken ?? refreshToken,
                    expirationDate: tokens.expirationDate,
                    origin: agentOrigin,
                    issuer: issuerString
                ), agentID: agentID)
            }
            return tokens.accessToken
        }
        refreshTask = task
        do {
            let accessToken = try await task.value
            refreshTask = nil
            return accessToken
        } catch {
            refreshTask = nil
            // A refresh the token endpoint rejects outright would otherwise leave the expired
            // credentials in place, so every request retried the token endpoint; drop them so the
            // agent reads as needing sign-in. A transient failure keeps them so it retries.
            let nsError = error as NSError
            let rejections: [OIDErrorCodeOAuthToken] = [.invalidGrant, .invalidClient, .unauthorizedClient]
            if nsError.domain == OIDOAuthTokenErrorDomain,
               rejections.contains(where: { $0.rawValue == nsError.code }) {
                keychain.deleteA2AAgentOIDCCredentials(agentID: agentID)
                throw A2AError.authenticationRequired
            }
            throw error
        }
    }

    private func issuer() throws -> URL {
        guard let url = agent.cardOpenIDConnectURL.flatMap(URL.init(string:)) else {
            throw A2AError.authenticationRequired
        }
        return url
    }

    private func origin() -> String {
        A2AAgentOrigin.originString(from: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/"))
    }
}

private struct A2AAgentAppAuthErrorMapper: AppAuthOIDCErrorMapper {
    @MainActor
    func authorizationError(from error: Error?) -> Error {
        guard let error else { return A2AError.authenticationRequired }
        return error
    }

    @MainActor
    func refreshError(from error: Error?) -> Error {
        guard let error else { return A2AError.authenticationRequired }
        return error
    }
}

//
//  A2AAgentOIDCAuthManager.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

@MainActor
final class A2AAgentOIDCAuthManager {
    private let agent: A2AAgentRecord
    private let settingsManager: SettingsManagerProtocol
    private let keychainManager: KeychainManagerProtocol
    private let oidcManager: AppAuthOIDCManager
    private let discovery: any KagentOIDCDiscovering
    private var refreshTask: Task<String, Error>?

    init(
        agent: A2AAgentRecord,
        settingsManager: SettingsManagerProtocol,
        keychainManager: KeychainManagerProtocol,
        discovery: any KagentOIDCDiscovering = KagentOIDCDiscovery(),
        presentationProvider: any AppAuthOIDCPresentationProviding = DefaultAppAuthOIDCPresentationProvider()
    ) {
        self.agent = agent
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.discovery = discovery
        oidcManager = AppAuthOIDCManager(
            redirectURL: URL(string: "jackfield://kagent-oauth-callback") ?? URL(fileURLWithPath: "/"),
            errorMapper: A2AAgentAppAuthErrorMapper(),
            presentationProvider: presentationProvider
        )
    }

    func signIn() async throws {
        let issuerURL = try issuer()
        let configuration = try await discovery.discoverConfiguration(issuer: issuerURL)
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
            clientID: "jackfield",
            redirectURL: KagentAuthManager.redirectURL,
            scopes: KagentAuthManager.scopes
        ))
        _ = keychainManager.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            expirationDate: tokens.expirationDate,
            origin: origin(),
            issuer: configuration.issuer.absoluteString
        ), agentID: agent.id)
    }

    func validAccessToken() async throws -> String {
        guard let credentials = keychainManager.getA2AAgentOIDCCredentials(agentID: agent.id),
              credentials.origin == origin() else {
            throw A2AError.authenticationRequired
        }
        if let expirationDate = credentials.expirationDate,
           expirationDate.timeIntervalSinceNow <= KagentAuthManager.refreshSkew {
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
        let task = Task {
            defer { self.refreshTask = nil }
            let tokens = try await self.oidcManager.refresh(
                authorizationEndpoint: authorizationEndpoint,
                tokenEndpoint: tokenEndpoint,
                issuer: issuer,
                clientID: "jackfield",
                refreshToken: refreshToken
            )
            _ = self.keychainManager.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken ?? refreshToken,
                expirationDate: tokens.expirationDate,
                origin: self.origin(),
                issuer: metadata.issuer
            ), agentID: self.agent.id)
            return tokens.accessToken
        }
        refreshTask = task
        return try await task.value
    }

    private func issuer() throws -> URL {
        guard let url = agent.cardOpenIDConnectURL.flatMap(URL.init(string:)) else { throw A2AError.authenticationRequired }
        return url
    }

    private func origin() -> String {
        A2AAgentOrigin.originString(from: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/"))
    }
}

private struct A2AAgentAppAuthErrorMapper: AppAuthOIDCErrorMapper {
    @MainActor
    func authorizationError(from error: Error?) -> Error {
        KagentAuthManager.signInError(from: error)
    }

    @MainActor
    func refreshError(from error: Error?) -> Error {
        KagentAuthManager.rejectedGrantError(from: error)
    }
}

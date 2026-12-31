//
//  A2ATestStubs.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import Foundation
@testable import openclient_llm

@MainActor
final class StubA2AAgentStore: A2AAgentStoreProtocol {
    var agents: [A2AAgentRecord] = []
    let settingsManager: SettingsManagerProtocol
    let keychainManager: KeychainManagerProtocol
    private var oidcManagers: [String: A2AAgentOIDCAuthManager] = [:]

    init(
        settingsManager: SettingsManagerProtocol = MockSettingsManager(),
        keychainManager: KeychainManagerProtocol = MockKeychainManager()
    ) {
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
    }

    private(set) var refreshCount = 0

    func listAgents() -> [A2AAgentRecord] { agents }
    @discardableResult
    func refreshAgents() -> [A2AAgentRecord] {
        refreshCount += 1
        return agents
    }
    @discardableResult
    func save(_ agent: A2AAgentRecord) -> A2AAgentRecord {
        agents.append(agent)
        return agent
    }
    @discardableResult
    func delete(agentID: String) -> Bool {
        agents.removeAll { $0.id == agentID }
        return true
    }

    func setCredential(for agent: A2AAgentRecord, token: String) -> Bool {
        guard let credentialKey = agent.credentialKey else { return false }
        let origin = A2AAgentOrigin.originString(
            from: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/")
        )
        return keychainManager.setA2AAgentCredential(
            A2AAgentCredential(token: token, origin: origin),
            agentID: credentialKey
        )
    }

    func hasValidCredential(for agent: A2AAgentRecord) -> Bool {
        guard let credentialKey = agent.credentialKey else { return false }
        let origin = A2AAgentOrigin.originString(
            from: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/")
        )
        switch agent.authentication {
        case .none:
            return false
        case .apiKey, .bearerToken:
            guard let credential = keychainManager.getA2AAgentCredential(agentID: credentialKey) else {
                return false
            }
            return !credential.token.isEmpty && credential.origin == origin
        case .openIDConnect:
            guard let credentials = keychainManager.getA2AAgentOIDCCredentials(agentID: credentialKey),
                  !credentials.accessToken.isEmpty,
                  credentials.origin == origin,
                  case .openIDConnect(let issuer, _) = agent.credentialIdentity?.scheme,
                  A2AOIDCIssuer.normalized(credentials.issuer) == issuer else { return false }
            return true
        }
    }

    func signedInPrincipal(for agent: A2AAgentRecord) -> String? {
        guard hasValidCredential(for: agent), let credentialKey = agent.credentialKey,
              let credentials = keychainManager.getA2AAgentOIDCCredentials(agentID: credentialKey) else { return nil }
        return credentials.principal ?? A2AOIDCPrincipal.label(fromIDToken: credentials.idToken)
    }

    @discardableResult
    func signOut(agentID: String) -> [A2AAgentRecord] {
        guard let agent = agents.first(where: { $0.id == agentID }) else { return [] }
        let affected = agent.credentialIdentity.map { identity in
            agents.filter { $0.credentialIdentity == identity }
        } ?? [agent]
        for item in affected {
            for id in [item.id] + item.legacyIDs {
                keychainManager.deleteA2AAgentCredential(agentID: id)
                keychainManager.deleteA2AAgentOIDCCredentials(agentID: id)
                settingsManager.setA2AAgentOAuthMetadata(nil, agentID: id)
            }
            if let credentialKey = item.credentialKey {
                keychainManager.deleteA2AAgentCredential(agentID: credentialKey)
                keychainManager.deleteA2AAgentOIDCCredentials(agentID: credentialKey)
                settingsManager.setA2AAgentOAuthMetadata(nil, agentID: credentialKey)
                oidcManagers.removeValue(forKey: credentialKey)
            }
        }
        return affected
    }

    func repository(for agent: A2AAgentRecord) -> any A2ARepository { fatalError() }
    func header(for agent: A2AAgentRecord) async throws -> A2ARequestHeader? { nil }

    func oidcManager(for agent: A2AAgentRecord) -> A2AAgentOIDCAuthManager {
        let key = agent.credentialKey ?? agent.id
        if let existing = oidcManagers[key] { return existing }
        let manager = A2AAgentOIDCAuthManager(
            agent: agent,
            settingsManager: settingsManager,
            keychainManager: keychainManager
        )
        oidcManagers[key] = manager
        return manager
    }

    @discardableResult
    func handleOAuthCallback(_ url: URL) -> Bool {
        for manager in oidcManagers.values where manager.handleCallbackURL(url) { return true }
        return false
    }
}

// MARK: - StubOIDCDiscoveryResolver

/// Returns a fixed OpenID Connect configuration so a sign-in can be driven without a network.
struct StubOIDCDiscoveryResolver: A2AOIDCDiscovering {
    var scopesSupported: [String] = []

    func discoverConfiguration(discoveryURL: URL) async throws -> A2AOIDCConfiguration {
        guard let issuer = URL(string: "https://id.example.com"),
              let authorizationEndpoint = URL(string: "https://id.example.com/authorize"),
              let tokenEndpoint = URL(string: "https://id.example.com/token"),
              let revocationEndpoint = URL(string: "https://id.example.com/revoke") else {
            throw A2AError.invalidResponse
        }
        return A2AOIDCConfiguration(
            issuer: issuer,
            authorizationEndpoint: authorizationEndpoint,
            tokenEndpoint: tokenEndpoint,
            revocationEndpoint: revocationEndpoint,
            scopesSupported: scopesSupported
        )
    }
}

// MARK: - StubOIDCFlowSession

/// The in-flight authorization session the stub hands back. It records the resume URL so a test
/// can assert the callback flowed through, and completes immediately because the stub already
/// delivered the auth state.
final class StubOIDCFlowSession: NSObject, OIDExternalUserAgentSession {
    private(set) var lastResumedURL: URL?
    private(set) var cancelCount = 0
    private(set) var failures: [any Error] = []

    func cancel() {
        cancelCount += 1
    }

    func cancel(completion: (() -> Void)?) {
        cancelCount += 1
        completion?()
    }

    /// The deprecated single-argument form AppAuth still declares on the protocol.
    func resumeExternalUserAgentFlow(with URL: URL) -> Bool {
        lastResumedURL = URL
        return true
    }

    /// The throwing form the production code calls; its `BOOL` result folds into `throws`.
    func resumeExternalUserAgentFlow(_ URL: URL) throws {
        lastResumedURL = URL
    }

    func failExternalUserAgentFlowWithError(_ error: any Error) {
        failures.append(error)
    }
}

// MARK: - StubOIDCPresentationProvider

/// Completes the authorization flow immediately with a fixed token set, recording what the
/// authorization request asked for so a test can assert on the scopes and client.
///
/// `@unchecked Sendable` invariant: the protocol is `@MainActor`, so the static properties are
/// read and written only on the main actor, and every test that touches them is a `@MainActor`
/// XCTest class; no other context does.
final class StubOIDCPresentationProvider: AppAuthOIDCPresentationProviding, @unchecked Sendable {
    nonisolated(unsafe) static var capturedScopes: [String]?
    nonisolated(unsafe) static var capturedClientID: String?
    /// The ID token the token response carries, or nil for a response without one.
    nonisolated(unsafe) static var idToken: String?

    func presentAuthorizationRequest(
        _ request: OIDAuthorizationRequest,
        callback: @escaping OIDAuthStateAuthorizationCallback
    ) throws -> any OIDExternalUserAgentSession {
        Self.capturedClientID = request.clientID
        Self.capturedScopes = request.scope?.split(separator: " ").map(String.init)

        let tokenRequest = OIDTokenRequest(
            configuration: request.configuration,
            grantType: OIDGrantTypeAuthorizationCode,
            authorizationCode: "auth-code",
            redirectURL: request.redirectURL,
            clientID: request.clientID,
            clientSecret: nil,
            scopes: nil,
            refreshToken: nil,
            codeVerifier: nil,
            additionalParameters: nil
        )
        var parameters: [String: NSCopying & NSObjectProtocol] = [
            "access_token": "access-1" as NSString,
            "refresh_token": "refresh-1" as NSString,
            "expires_in": NSNumber(value: 3600),
            "token_type": "Bearer" as NSString
        ]
        if let idToken = Self.idToken { parameters["id_token"] = idToken as NSString }
        let tokenResponse = OIDTokenResponse(request: tokenRequest, parameters: parameters)
        let authResponse = OIDAuthorizationResponse(request: request, parameters: [
            "code": "auth-code" as NSString,
            "state": (request.state ?? "state") as NSString,
        ])
        let authState = OIDAuthState(authorizationResponse: authResponse, tokenResponse: tokenResponse)
        callback(authState, nil)
        return StubOIDCFlowSession()
    }
}

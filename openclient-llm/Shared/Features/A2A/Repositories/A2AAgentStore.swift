//
//  A2AAgentStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AAgentStoreProtocol

@MainActor
protocol A2AAgentStoreProtocol: Sendable {
    func listAgents() -> [A2AAgentRecord]
    func save(_ agent: A2AAgentRecord)
    func delete(agentID: String)
    func repository(for agent: A2AAgentRecord) -> any A2ARepository
    func header(for agent: A2AAgentRecord) async throws -> A2ARequestHeader?
    func oidcManager(for agent: A2AAgentRecord) -> A2AAgentOIDCAuthManager
    @discardableResult
    func handleOAuthCallback(_ url: URL) -> Bool
}

// MARK: - A2AAgentStore

@MainActor
final class A2AAgentStore: A2AAgentStoreProtocol {
    static let shared = A2AAgentStore()

    private let settingsManager: SettingsManagerProtocol
    private let keychainManager: KeychainManagerProtocol
    private let transportFactory: @Sendable () -> any A2ATransport
    private let oidcDiscovery: any A2AOIDCDiscovering
    private let oidcPresentationProvider: any AppAuthOIDCPresentationProviding
    private let revokeSession: URLSession
    private let oidcManagers: LockedBox<[String: A2AAgentOIDCAuthManager]>

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        keychainManager: KeychainManagerProtocol = KeychainManager(),
        transportFactory: @escaping @Sendable () -> any A2ATransport = { URLSessionA2ATransport() },
        oidcDiscovery: any A2AOIDCDiscovering = A2AOIDCDiscovery(),
        oidcPresentationProvider: any AppAuthOIDCPresentationProviding = DefaultAppAuthOIDCPresentationProvider(),
        revokeSession: URLSession = .shared
    ) {
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.transportFactory = transportFactory
        self.oidcDiscovery = oidcDiscovery
        self.oidcPresentationProvider = oidcPresentationProvider
        self.revokeSession = revokeSession
        oidcManagers = LockedBox([:])
    }

    func listAgents() -> [A2AAgentRecord] {
        settingsManager.getA2AAgents()
    }

    func save(_ agent: A2AAgentRecord) {
        var agents = listAgents().filter { $0.id != agent.id }
        agents.append(agent)
        settingsManager.setA2AAgents(agents)
    }

    func delete(agentID: String) {
        // Capture the OIDC tokens and endpoints before removal so the revocation below can use
        // them once the agent's records are gone.
        let oidcCredentials = keychainManager.getA2AAgentOIDCCredentials(agentID: agentID)
        let oauthMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: agentID)

        settingsManager.setA2AAgents(listAgents().filter { $0.id != agentID })
        settingsManager.setA2AAgentOAuthMetadata(nil, agentID: agentID)
        keychainManager.deleteA2AAgentCredential(agentID: agentID)
        keychainManager.deleteA2AAgentOIDCCredentials(agentID: agentID)
        _ = oidcManagers.withValue { $0.removeValue(forKey: agentID) }

        // Revoke the OIDC tokens (RFC 7009) so a removed agent leaves no live refresh token at the
        // authorization server.
        if let token = oidcCredentials?.refreshToken ?? oidcCredentials?.accessToken, !token.isEmpty,
           let revocationEndpoint = oauthMetadata?.revocationEndpoint.flatMap(URL.init(string:)) {
            let session = revokeSession
            Task {
                await AppAuthOIDCManager.revoke(
                    endpoint: revocationEndpoint,
                    clientID: A2AAgentOIDCAuthManager.clientID,
                    refreshToken: token,
                    session: session
                )
            }
        }
        NotificationCenter.default.post(name: .a2aAgentDidDelete, object: agentID)
    }

    func repository(for agent: A2AAgentRecord) -> any A2ARepository {
        let transport = A2AAuthenticatedTransport(
            base: transportFactory(),
            origin: A2AAgentOrigin.originString(from: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/")),
            headerProvider: { [weak self] in
                guard let self else { return nil }
                return try await self.header(for: agent)
            }
        )
        let endpoint = A2AAgentEndpoint(
            url: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/"),
            tenant: agent.tenant,
            supportsStreaming: agent.supportsStreaming
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        return A2AClientRepository(endpoint: endpoint, apiClient: client)
    }

    func header(for agent: A2AAgentRecord) async throws -> A2ARequestHeader? {
        switch agent.authentication {
        case .none:
            return nil
        case .apiKey:
            guard let credential = keychainManager.getA2AAgentCredential(agentID: agent.id),
                  credential.origin == endpointOrigin(for: agent),
                  let headerName = agent.headerName else { throw A2AError.authenticationRequired }
            let location: A2ARequestHeader.Location
            switch agent.apiKeyLocation?.lowercased() {
            case "query": location = .query
            case "cookie": location = .cookie
            default: location = .header
            }
            return A2ARequestHeader(name: headerName, value: credential.token, location: location)
        case .bearerToken:
            guard let credential = keychainManager.getA2AAgentCredential(agentID: agent.id),
                  credential.origin == endpointOrigin(for: agent) else { throw A2AError.authenticationRequired }
            return A2ARequestHeader(name: "Authorization", value: "Bearer \(credential.token)")
        case .openIDConnect:
            let accessToken = try await oidcManager(for: agent).validAccessToken()
            return A2ARequestHeader(name: "Authorization", value: "Bearer \(accessToken)")
        }
    }

    func oidcManager(for agent: A2AAgentRecord) -> A2AAgentOIDCAuthManager {
        if let existing = oidcManagers.withValue({ $0[agent.id] }) {
            return existing
        }
        let manager = A2AAgentOIDCAuthManager(
            agent: agent,
            settingsManager: settingsManager,
            keychainManager: keychainManager,
            discovery: oidcDiscovery,
            presentationProvider: oidcPresentationProvider
        )
        oidcManagers.withValue { $0[agent.id] = manager }
        return manager
    }

    /// Completes whichever agent's sign-in the callback belongs to. Each manager matches the
    /// callback's `state` against the flows it holds, so the one that started the sign-in resumes
    /// it and the rest ignore it.
    @discardableResult
    func handleOAuthCallback(_ url: URL) -> Bool {
        for manager in oidcManagers.withValue({ Array($0.values) }) where manager.handleCallbackURL(url) {
            return true
        }
        return false
    }

    private func endpointOrigin(for agent: A2AAgentRecord) -> String {
        A2AAgentOrigin.originString(from: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/"))
    }
}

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
        normalizeStoredAgents()
    }

    func save(_ agent: A2AAgentRecord) {
        var agents = listAgents()
        let saved: A2AAgentRecord
        if agent.id != agent.derivedID {
            moveIdentityData(from: agent.id, to: agent.derivedID)
            saved = rekeyed(agent, to: agent.derivedID)
        } else {
            saved = agent
        }
        agents.removeAll { $0.id == saved.id }
        agents.append(saved)
        settingsManager.setA2AAgents(agents)
    }

    func delete(agentID: String) {
        // Capture the OIDC tokens and endpoints before removal so the revocation below can use
        // them once the agent's records are gone.
        let oidcCredentials = keychainManager.getA2AAgentOIDCCredentials(agentID: agentID)
        let oauthMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: agentID)

        let agents = listAgents()
        let legacyIDs = agents.first(where: { $0.id == agentID })?.legacyIDs ?? []
        settingsManager.setA2AAgents(agents.filter { $0.id != agentID })
        settingsManager.setA2AAgentOAuthMetadata(nil, agentID: agentID)
        keychainManager.deleteA2AAgentCredential(agentID: agentID)
        keychainManager.deleteA2AAgentOIDCCredentials(agentID: agentID)
        for legacyID in legacyIDs where legacyID != agentID {
            settingsManager.setA2AAgentOAuthMetadata(nil, agentID: legacyID)
            keychainManager.deleteA2AAgentCredential(agentID: legacyID)
            keychainManager.deleteA2AAgentOIDCCredentials(agentID: legacyID)
        }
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

    /// The stored agents with every id re-keyed to the one derived from its card, so devices that
    /// added the same agent agree on it. Credentials and sign-in metadata move to the new id, the
    /// ids a record carried before stay on it so agent chats written with them stay findable, and
    /// records that collapse onto one id keep the newest. Returns the agents as they are stored
    /// now.
    @discardableResult
    private func normalizeStoredAgents() -> [A2AAgentRecord] {
        var stored = settingsManager.getA2AAgents()
        var changed = false
        for index in stored.indices {
            let agent = stored[index]
            let derived = agent.derivedID
            guard agent.id != derived else { continue }
            moveIdentityData(from: agent.id, to: derived)
            stored[index] = rekeyed(agent, to: derived)
            changed = true
        }
        // Two records that derive the same id are one agent added twice: the newest record stays,
        // with every id the replaced ones carried.
        var collapsed: [A2AAgentRecord] = []
        var indexByID: [String: Int] = [:]
        for agent in stored {
            if let existingIndex = indexByID[agent.id] {
                let existing = collapsed[existingIndex]
                collapsed[existingIndex] = A2AAgentRecord(
                    id: agent.id,
                    cardURL: agent.cardURL,
                    endpointURL: agent.endpointURL,
                    tenant: agent.tenant,
                    name: agent.name,
                    description: agent.description,
                    skills: agent.skills,
                    authentication: agent.authentication,
                    headerName: agent.headerName,
                    securitySchemeName: agent.securitySchemeName,
                    cardOpenIDConnectURL: agent.cardOpenIDConnectURL,
                    supportsStreaming: agent.supportsStreaming,
                    scopes: agent.scopes,
                    apiKeyLocation: agent.apiKeyLocation,
                    legacyIDs: mergeIDs(existing.legacyIDs, agent.legacyIDs)
                )
                changed = true
            } else {
                indexByID[agent.id] = collapsed.count
                collapsed.append(agent)
            }
        }
        if changed {
            settingsManager.setA2AAgents(collapsed)
        }
        return collapsed
    }

    /// Moves the credentials and sign-in metadata one id held under another, so a re-keyed agent
    /// keeps its sign-in.
    private func moveIdentityData(from oldID: String, to newID: String) {
        guard oldID != newID else { return }
        if let credential = keychainManager.getA2AAgentCredential(agentID: oldID) {
            keychainManager.setA2AAgentCredential(credential, agentID: newID)
        }
        keychainManager.deleteA2AAgentCredential(agentID: oldID)
        if let credentials = keychainManager.getA2AAgentOIDCCredentials(agentID: oldID) {
            keychainManager.setA2AAgentOIDCCredentials(credentials, agentID: newID)
        }
        keychainManager.deleteA2AAgentOIDCCredentials(agentID: oldID)
        if let metadata = settingsManager.getA2AAgentOAuthMetadata(agentID: oldID) {
            settingsManager.setA2AAgentOAuthMetadata(metadata, agentID: newID)
        }
        settingsManager.setA2AAgentOAuthMetadata(nil, agentID: oldID)
        // The manager holds the record it was built from; the next lookup builds one for the new
        // id.
        _ = oidcManagers.withValue { $0.removeValue(forKey: oldID) }
    }

    /// The record under the id derived from its card, keeping the ids it carried before.
    private func rekeyed(_ agent: A2AAgentRecord, to derivedID: String) -> A2AAgentRecord {
        A2AAgentRecord(
            id: derivedID,
            cardURL: agent.cardURL,
            endpointURL: agent.endpointURL,
            tenant: agent.tenant,
            name: agent.name,
            description: agent.description,
            skills: agent.skills,
            authentication: agent.authentication,
            headerName: agent.headerName,
            securitySchemeName: agent.securitySchemeName,
            cardOpenIDConnectURL: agent.cardOpenIDConnectURL,
            supportsStreaming: agent.supportsStreaming,
            scopes: agent.scopes,
            apiKeyLocation: agent.apiKeyLocation,
            legacyIDs: mergeIDs(agent.legacyIDs, [agent.id])
        )
    }

    /// The ids in order, without repeats.
    private func mergeIDs(_ groups: [String]...) -> [String] {
        var merged: [String] = []
        for group in groups {
            for id in group where !merged.contains(id) {
                merged.append(id)
            }
        }
        return merged
    }
}

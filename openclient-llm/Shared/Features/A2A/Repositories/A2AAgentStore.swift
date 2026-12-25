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
    private let oidcManagers: LockedBox<[OIDCManagerKey: A2AAgentOIDCAuthManager]>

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

    /// Saves an agent, in place of the record already stored for the same card. The ids the replaced
    /// record carried stay on the new one, and a sign-in the new record cannot use is dropped.
    func save(_ agent: A2AAgentRecord) {
        var agents = listAgents()
        var saved = agent
        if agent.id != agent.derivedID, moveIdentityData(from: agent.id, to: agent.derivedID) {
            saved = rekeyed(agent, to: agent.derivedID)
        }
        if let replaced = agents.first(where: { $0.id == saved.id }) {
            saved = copy(saved, id: saved.id, legacyIDs: mergeIDs(replaced.legacyIDs, saved.legacyIDs))
            if !replaced.sharesSignIn(with: saved) {
                discardSignIn(agentID: saved.id)
            }
        }
        agents.removeAll { $0.id == saved.id }
        agents.append(saved)
        settingsManager.setA2AAgents(agents)
    }

    func delete(agentID: String) {
        let agents = listAgents()
        let legacyIDs = agents.first(where: { $0.id == agentID })?.legacyIDs ?? []
        settingsManager.setA2AAgents(agents.filter { $0.id != agentID })
        discardSignIn(agentID: agentID)
        for legacyID in legacyIDs where legacyID != agentID {
            settingsManager.setA2AAgentOAuthMetadata(nil, agentID: legacyID)
            keychainManager.deleteA2AAgentCredential(agentID: legacyID)
            keychainManager.deleteA2AAgentOIDCCredentials(agentID: legacyID)
        }
        NotificationCenter.default.post(name: .a2aAgentDidDelete, object: agentID)
    }

    /// Removes the credentials, sign-in metadata and managers kept for an agent, and revokes its
    /// OIDC tokens (RFC 7009) so no live refresh token stays at the authorization server.
    private func discardSignIn(agentID: String) {
        // Capture the OIDC tokens and endpoints before removal so the revocation below can use
        // them once the records are gone.
        let oidcCredentials = keychainManager.getA2AAgentOIDCCredentials(agentID: agentID)
        let oauthMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: agentID)
        settingsManager.setA2AAgentOAuthMetadata(nil, agentID: agentID)
        keychainManager.deleteA2AAgentCredential(agentID: agentID)
        keychainManager.deleteA2AAgentOIDCCredentials(agentID: agentID)
        dropOIDCManagers(agentID: agentID)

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
    }

    private func dropOIDCManagers(agentID: String) {
        oidcManagers.withValue { managers in
            managers = managers.filter { $0.key.agentID != agentID }
        }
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

    /// The sign-in manager for an agent as this record describes it. An open chat can still hold the
    /// record an agent had before it was added again, so records that differ in what a manager was
    /// built from never share one: a token is checked against the endpoint it is about to go to.
    func oidcManager(for agent: A2AAgentRecord) -> A2AAgentOIDCAuthManager {
        let key = OIDCManagerKey(agent)
        if let existing = oidcManagers.withValue({ $0[key] }) {
            return existing
        }
        let manager = A2AAgentOIDCAuthManager(
            agent: agent,
            settingsManager: settingsManager,
            keychainManager: keychainManager,
            discovery: oidcDiscovery,
            presentationProvider: oidcPresentationProvider
        )
        oidcManagers.withValue { $0[key] = manager }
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
            // A move whose Keychain write failed leaves the record under its old id, so the
            // next read retries it.
            guard moveIdentityData(from: agent.id, to: derived) else { continue }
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
                    signInToken: agent.signInToken,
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
    /// keeps its sign-in. An old entry is deleted only after the new one is stored, so a failed
    /// write leaves the old entry in place, and the sign-in metadata follows the credentials only
    /// once every write succeeded, so a failed move leaves the metadata under the old id too. The
    /// next read retries a move that failed. Returns whether every entry that was moved is now
    /// stored under the new id.
    private func moveIdentityData(from oldID: String, to newID: String) -> Bool {
        guard oldID != newID else { return true }
        let credentialMoved = moveCredential(from: oldID, to: newID)
        let oidcMoved = moveOIDCCredentials(from: oldID, to: newID)
        let moved = credentialMoved && oidcMoved
        if moved {
            if let metadata = settingsManager.getA2AAgentOAuthMetadata(agentID: oldID) {
                settingsManager.setA2AAgentOAuthMetadata(metadata, agentID: newID)
            }
            settingsManager.setA2AAgentOAuthMetadata(nil, agentID: oldID)
        }
        // The manager holds the record it was built from; the next lookup builds one for the new
        // id.
        dropOIDCManagers(agentID: oldID)
        return moved
    }

    /// Moves the stored API key or bearer token one id held under another. The old entry is
    /// deleted only after the new one is stored; a failed read fails the move so the next read
    /// retries it. Returns whether the entry moved or was genuinely absent.
    private func moveCredential(from oldID: String, to newID: String) -> Bool {
        switch keychainManager.readA2AAgentCredential(agentID: oldID) {
        case .found(let credential):
            guard keychainManager.setA2AAgentCredential(credential, agentID: newID) else { return false }
            keychainManager.deleteA2AAgentCredential(agentID: oldID)
            return true
        case .notFound:
            return true
        case .failed:
            return false
        }
    }

    /// Moves the stored OpenID Connect credentials one id held under another, with the same
    /// store-then-delete order and read-failure handling as the plain credential.
    private func moveOIDCCredentials(from oldID: String, to newID: String) -> Bool {
        switch keychainManager.readA2AAgentOIDCCredentials(agentID: oldID) {
        case .found(let credentials):
            guard keychainManager.setA2AAgentOIDCCredentials(credentials, agentID: newID) else { return false }
            keychainManager.deleteA2AAgentOIDCCredentials(agentID: oldID)
            return true
        case .notFound:
            return true
        case .failed:
            return false
        }
    }

    /// The record under the id derived from its card, keeping the ids it carried before.
    private func rekeyed(_ agent: A2AAgentRecord, to derivedID: String) -> A2AAgentRecord {
        copy(agent, id: derivedID, legacyIDs: mergeIDs(agent.legacyIDs, [agent.id]))
    }

    private func copy(_ agent: A2AAgentRecord, id: String, legacyIDs: [String]) -> A2AAgentRecord {
        A2AAgentRecord(
            id: id,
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
            signInToken: agent.signInToken,
            legacyIDs: legacyIDs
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

// MARK: - OIDCManagerKey

/// What a sign-in manager is built from: a record that differs in any of these needs its own.
private nonisolated struct OIDCManagerKey: Hashable, Sendable {
    let agentID: String
    let endpointURL: String
    let openIDConnectURL: String?
    let scopes: [String]
    let signInToken: A2ASignInToken

    init(_ agent: A2AAgentRecord) {
        agentID = agent.id
        endpointURL = agent.endpointURL
        openIDConnectURL = agent.cardOpenIDConnectURL
        scopes = agent.scopes
        signInToken = agent.signInToken
    }
}

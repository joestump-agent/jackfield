//
//  A2AAgentStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

typealias A2AStoredCredential = A2AAgentCredential
typealias A2AStoredOIDCCredentials = A2AAgentOIDCCredentials

// MARK: - A2AAgentStoreProtocol

@MainActor
protocol A2AAgentStoreProtocol: Sendable {
    func listAgents() -> [A2AAgentRecord]
    @discardableResult func save(_ agent: A2AAgentRecord) -> A2AAgentRecord
    func setCredential(for agent: A2AAgentRecord, token: String) -> Bool
    func delete(agentID: String)
    @discardableResult func signOut(agentID: String) -> [A2AAgentRecord]
    func hasValidCredential(for agent: A2AAgentRecord) -> Bool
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

    internal let settingsManager: SettingsManagerProtocol
    internal let keychainManager: KeychainManagerProtocol
    private let transportFactory: @Sendable () -> any A2ATransport
    private let oidcDiscovery: any A2AOIDCDiscovering
    private let oidcPresentationProvider: any AppAuthOIDCPresentationProviding
    private let revokeSession: URLSession
    internal let credentialStorage: A2ACredentialStorage
    private let oidcManagers: LockedBox<[OIDCManagerKey: OIDCManagerEntry]>
    internal var retiredCredentialIDs: [String: [String]] {
        settingsManager.getA2ACredentialProvenanceState().retired
    }

    internal func readCredentialProvenanceState() -> A2ACredentialProvenanceState? {
        guard case .found(let state) = settingsManager.readA2ACredentialProvenanceState() else {
            return nil
        }
        return state
    }

    /// Persists the retry set and verifies the write. SettingsManager's write API has no result,
    /// so a read-back is the only way to avoid reporting a cleanup as durable when it was not.
    @discardableResult
    internal func setRetiredCredentialIDs(_ ids: [String], for credentialKey: String) -> Bool {
        let previous: A2ACredentialProvenanceState
        switch settingsManager.readA2ACredentialProvenanceState() {
        case .found(let state): previous = state
        case .notFound: previous = A2ACredentialProvenanceState()
        case .corrupt, .failed: return false
        }
        var state = previous
        state.retired[credentialKey] = ids.isEmpty ? nil : ids
        guard settingsManager.writeA2ACredentialProvenanceState(state) else {
            _ = settingsManager.writeA2ACredentialProvenanceState(previous)
            return false
        }
        guard case .found(let stored) = settingsManager.readA2ACredentialProvenanceState(),
              stored == state else {
            _ = settingsManager.writeA2ACredentialProvenanceState(previous)
            return false
        }
        return true
    }

    /// Writes a record list and verifies it before any credential cleanup is allowed to proceed.
    /// If the write did not take, make a best effort to restore the previous list.
    @discardableResult
    internal func persistAgents(_ agents: [A2AAgentRecord], previous: [A2AAgentRecord]) -> Bool {
        guard settingsManager.writeA2AAgents(agents) else {
            _ = settingsManager.writeA2AAgents(previous)
            return false
        }
        guard case .found(let stored) = settingsManager.readA2AAgents(), stored == agents else {
            _ = settingsManager.writeA2AAgents(previous)
            return false
        }
        return true
    }

    /// Checked deletion is preferred. The legacy call keeps older conformers working; the read-back
    /// makes the compatibility path fail closed when the entry was not actually removed.
    @discardableResult
    internal func deleteStoredCredential(at agentID: String) -> Bool {
        if !keychainManager.deleteA2AAgentCredentialChecked(agentID: agentID) {
            keychainManager.deleteA2AAgentCredential(agentID: agentID)
        }
        if case .notFound = keychainManager.readA2AAgentCredential(agentID: agentID) { return true }
        return false
    }

    @discardableResult
    internal func deleteStoredOIDCCredentials(at agentID: String) -> Bool {
        if !keychainManager.deleteA2AAgentOIDCCredentialsChecked(agentID: agentID) {
            keychainManager.deleteA2AAgentOIDCCredentials(agentID: agentID)
        }
        if case .notFound = keychainManager.readA2AAgentOIDCCredentials(agentID: agentID) { return true }
        return false
    }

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
        credentialStorage = A2ACredentialStorage(
            settingsManager: settingsManager,
            keychainManager: keychainManager
        )
        oidcManagers = LockedBox([:])
    }

    func listAgents() -> [A2AAgentRecord] {
        let agents = normalizeStoredAgents()
        credentialStorage.migrate(agents: agents)
        retryRetiredCredentialCleanups(agents: agents)
        reconcileOIDCManagers(agents: agents)
        return agents
    }

    @discardableResult
    func save(_ agent: A2AAgentRecord) -> A2AAgentRecord {
        let agents = listAgents()
        let replaced = agents.first {
            $0.id == agent.derivedID || $0.id == agent.id || $0.legacyIDs.contains(agent.id)
        }
        let preservesSignIn = replaced?.sharesSignIn(with: agent) ?? true
        let affected = replaced.map { old in
            agents.filter { $0.credentialIdentity == old.credentialIdentity }
        } ?? []

        func withReplaced(_ record: A2AAgentRecord) -> A2AAgentRecord {
            guard let replaced else { return record }
            return copy(
                record,
                id: record.id,
                legacyIDs: mergeIDs(replaced.legacyIDs, record.legacyIDs, [replaced.id]),
                additionalAgents: [replaced]
            )
        }
        func agentsReplacing(_ saved: A2AAgentRecord) -> [A2AAgentRecord] {
            var result = agents
            result.removeAll {
                $0.id == saved.id || $0.id == agent.id || $0.id == replaced?.id
            }
            result.append(saved)
            return result
        }
        func finish(_ saved: A2AAgentRecord, remaining: [A2AAgentRecord]) -> A2AAgentRecord {
            if let replaced, replaced.credentialIdentity != saved.credentialIdentity {
                // The new record is durable before the old sign-in is touched. If revocation or
                // cleanup fails, restore the old record rather than reporting a successful replacement.
                guard cleanupRemovedAgent(replaced, remaining: remaining, affected: affected) else {
                    _ = persistAgents(agents, previous: remaining)
                    let current = settingsManager.getA2AAgents()
                    reconcileOIDCManagers(agents: current)
                    return current.record(named: replaced.id) ?? replaced
                }
            }
            credentialStorage.migrate(agents: remaining)
            reconcileOIDCManagers(agents: remaining)
            return saved
        }
        func currentRecord(fallback: A2AAgentRecord) -> A2AAgentRecord {
            let current = settingsManager.getA2AAgents()
            return current.record(named: agent.id) ?? current.record(named: agent.derivedID) ??
                replaced ?? fallback
        }

        let rekeyedRecord = agent.id == agent.derivedID ? agent : rekeyed(agent, to: agent.derivedID)
        let saved = withReplaced(rekeyedRecord)
        let needsMove = agent.id != agent.derivedID && preservesSignIn
        if needsMove {
            let finalAgents = agentsReplacing(saved)
            let destination = agent.credentialKey ?? agent.derivedID
            let moved = moveIdentityData(from: agent.id, to: destination, commit: {
                persistAgents(finalAgents, previous: agents)
            })
            if moved {
                return finish(saved, remaining: finalAgents)
            }
            // A failed move leaves the new record under its old id, just as it did before the
            // transaction was introduced. The original credentials and metadata remain there.
            let fallback = withReplaced(agent)
            let fallbackAgents = agentsReplacing(fallback)
            guard persistAgents(fallbackAgents, previous: settingsManager.getA2AAgents()) else {
                let current = settingsManager.getA2AAgents()
                reconcileOIDCManagers(agents: current)
                return currentRecord(fallback: fallback)
            }
            return finish(fallback, remaining: fallbackAgents)
        }

        let finalAgents = agentsReplacing(saved)
        guard persistAgents(finalAgents, previous: agents) else {
            let current = settingsManager.getA2AAgents()
            reconcileOIDCManagers(agents: current)
            return currentRecord(fallback: saved)
        }
        return finish(saved, remaining: finalAgents)
    }

    func setCredential(for agent: A2AAgentRecord, token: String) -> Bool {
        guard let credentialKey = agent.credentialKey else { return false }
        let origin = endpointOrigin(for: agent)
        guard keychainManager.setA2AAgentCredential(
            A2AAgentCredential(token: token, origin: origin, credentialKey: credentialKey),
            agentID: credentialKey
        ) else { return false }
        _ = listAgents()
        return true
    }

    func delete(agentID: String) {
        let agents = listAgents()
        guard let agent = agents.record(named: agentID) else { return }
        let remaining = agents.filter { $0.id != agent.id }
        let affected = agent.credentialIdentity.map { identity in
            agents.filter { $0.credentialIdentity == identity }
        } ?? [agent]
        guard persistAgents(remaining, previous: agents) else {
            reconcileOIDCManagers(agents: agents)
            return
        }
        guard cleanupRemovedAgent(agent, remaining: remaining, affected: affected) else {
            // Keep the record and its retry IDs when cleanup or revocation did not complete. No
            // deletion notification is posted until both the record and credentials are durable.
            _ = persistAgents(agents, previous: remaining)
            let current = settingsManager.getA2AAgents()
            credentialStorage.migrate(agents: current)
            reconcileOIDCManagers(agents: current)
            return
        }
        credentialStorage.migrate(agents: remaining)
        reconcileOIDCManagers(agents: remaining)
        NotificationCenter.default.post(name: .a2aAgentDidDelete, object: agentID)
    }

    @discardableResult
    func signOut(agentID: String) -> [A2AAgentRecord] {
        let agents = listAgents()
        guard let agent = agents.record(named: agentID) else { return [] }
        guard let identity = agent.credentialIdentity else {
            guard discardLegacySignIn(agent: agent) else { return [] }
            reconcileOIDCManagers(agents: agents.filter { $0.id != agent.id })
            return [agent]
        }
        let affected = agents.filter { $0.credentialIdentity == identity }
        guard discardSharedSignIn(identity: identity, legacyAgents: affected) else { return [] }
        reconcileOIDCManagers(agents: agents.filter { $0.credentialIdentity != identity })
        return affected
    }

    func hasValidCredential(for agent: A2AAgentRecord) -> Bool {
        guard let identity = agent.credentialIdentity,
              let credentialKey = agent.credentialKey else { return false }
        switch agent.authentication {
        case .none:
            return false
        case .apiKey, .bearerToken:
            return credentialStorage.staticCredential(
                identity: identity,
                credentialKey: credentialKey
            ) != nil
        case .openIDConnect:
            return credentialStorage.oidcCredentials(
                identity: identity,
                credentialKey: credentialKey
            ) != nil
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
            guard let identity = agent.credentialIdentity,
                  let credentialKey = agent.credentialKey,
                  let credential = credentialStorage.staticCredential(
                    identity: identity,
                    credentialKey: credentialKey
                  ),
                  let headerName = agent.headerName else { throw A2AError.authenticationRequired }
            let location: A2ARequestHeader.Location
            switch agent.apiKeyLocation?.lowercased() {
            case "query": location = .query
            case "cookie": location = .cookie
            default: location = .header
            }
            return A2ARequestHeader(name: headerName, value: credential.token, location: location)
        case .bearerToken:
            guard let identity = agent.credentialIdentity,
                  let credentialKey = agent.credentialKey,
                  let credential = credentialStorage.staticCredential(
                    identity: identity,
                    credentialKey: credentialKey
                  ) else { throw A2AError.authenticationRequired }
            return A2ARequestHeader(name: "Authorization", value: "Bearer \(credential.token)")
        case .openIDConnect:
            guard let current = settingsManager.getA2AAgents().record(named: agent.id),
                  current.credentialIdentity == agent.credentialIdentity else {
                throw A2AError.authenticationRequired
            }
            let accessToken = try await oidcManager(for: agent).validAccessToken()
            return A2ARequestHeader(name: "Authorization", value: "Bearer \(accessToken)")
        }
    }

    @discardableResult
    func handleOAuthCallback(_ url: URL) -> Bool {
        for manager in oidcManagers.withValue({ $0.values.map(\.manager) }) where manager.handleCallbackURL(url) {
            return true
        }
        return false
    }

    private func endpointOrigin(for agent: A2AAgentRecord) -> String {
        A2AAgentOrigin.originString(from: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/"))
    }

    @discardableResult
    private func normalizeStoredAgents() -> [A2AAgentRecord] {
        var stored = settingsManager.getA2AAgents()
        for index in stored.indices {
            let agent = stored[index]
            let derived = agent.derivedID
            guard agent.id != derived else { continue }
            var candidate = stored
            candidate[index] = rekeyed(agent, to: derived)
            let previous = settingsManager.getA2AAgents()
            let destination = agent.credentialKey ?? derived
            let moved = moveIdentityData(from: agent.id, to: destination, commit: {
                persistAgents(candidate, previous: previous)
            })
            if moved { stored = candidate }
        }
        var collapsed: [A2AAgentRecord] = []
        var indexByID: [String: Int] = [:]
        for agent in stored {
            if let existingIndex = indexByID[agent.id] {
                let existing = collapsed[existingIndex]
                collapsed[existingIndex] = copy(
                    agent,
                    id: agent.id,
                    legacyIDs: mergeIDs(existing.legacyIDs, agent.legacyIDs, [existing.id, agent.id]),
                    additionalAgents: [existing]
                )
            } else {
                indexByID[agent.id] = collapsed.count
                collapsed.append(agent)
            }
        }
        if collapsed != stored {
            let previous = settingsManager.getA2AAgents()
            guard persistAgents(collapsed, previous: previous) else { return stored }
        }
        return collapsed
    }

}

extension A2AAgentStore {
    func oidcManager(for agent: A2AAgentRecord) -> A2AAgentOIDCAuthManager {
        let key = OIDCManagerKey(agent)
        if let existing = oidcManagers.withValue({ $0[key] }) {
            return existing.manager
        }
        let entry = makeOIDCManagerEntry(for: agent)
        let installed = oidcManagers.withValue { managers -> A2AAgentOIDCAuthManager in
            if let existing = managers[key] { return existing.manager }
            managers[key] = entry
            return entry.manager
        }
        if installed !== entry.manager { entry.manager.cancel() }
        return installed
    }

    private func makeOIDCManagerEntry(for agent: A2AAgentRecord) -> OIDCManagerEntry {
        let manager = A2AAgentOIDCAuthManager(
            agent: agent,
            settingsManager: settingsManager,
            keychainManager: keychainManager,
            credentialStorage: credentialStorage,
            discovery: oidcDiscovery,
            presentationProvider: oidcPresentationProvider
        )
        return OIDCManagerEntry(
            manager: manager,
            source: agent,
            aliases: Set(agentAliases(agent)),
            authorizationSnapshot: manager.authorizationSnapshot,
            generation: manager.generation
        )
    }

    internal func agentAliases(_ agent: A2AAgentRecord) -> [String] {
        mergeIDs([agent.id, agent.derivedID], agent.legacyIDs)
    }

    private func managerAgent(for group: [A2AAgentRecord]) -> A2AAgentRecord? {
        guard let first = group.first else { return nil }
        let aliases = group.flatMap(agentAliases)
        return copy(first, id: first.id, legacyIDs: aliases, additionalAgents: Array(group.dropFirst()))
    }

    private func migrateCanonicalCredentials(for agent: A2AAgentRecord, agents: [A2AAgentRecord]) {
        guard let identity = agent.credentialIdentity else { return }
        credentialStorage.migrate(agents: agents.filter { $0.credentialIdentity == identity })
    }

    private func desiredOIDCManagers(agents: [A2AAgentRecord]) -> [OIDCManagerKey: A2AAgentRecord] {
        var groups: [OIDCManagerKey: [A2AAgentRecord]] = [:]
        for agent in agents {
            groups[OIDCManagerKey(agent), default: []].append(agent)
        }
        var desired: [OIDCManagerKey: A2AAgentRecord] = [:]
        for (key, group) in groups {
            guard let agent = managerAgent(for: group) else { continue }
            desired[key] = agent
        }
        return desired
    }

    private func reconcileOIDCManagers(agents: [A2AAgentRecord]) {
        let desired = desiredOIDCManagers(agents: agents)
        let current = oidcManagers.withValue { $0 }
        var staleKeys: Set<OIDCManagerKey> = []
        var staleManagers: [A2AAgentOIDCAuthManager] = []
        for (key, entry) in current {
            guard let source = desired[key], isCurrentManagerEntry(entry, source: source) else {
                staleKeys.insert(key)
                staleManagers.append(entry.manager)
                continue
            }
        }
        if !staleKeys.isEmpty {
            oidcManagers.withValue { managers in
                for key in staleKeys { managers.removeValue(forKey: key) }
            }
        }
        for manager in staleManagers { manager.cancel() }

        for (key, source) in desired where current[key] == nil || staleKeys.contains(key) {
            let entry = makeOIDCManagerEntry(for: source)
            let installed = oidcManagers.withValue { managers -> (manager: A2AAgentOIDCAuthManager, inserted: Bool) in
                if let existing = managers[key] { return (existing.manager, false) }
                managers[key] = entry
                return (entry.manager, true)
            }
            if !installed.inserted { entry.manager.cancel() }
        }
    }

    private func isCurrentManagerEntry(_ entry: OIDCManagerEntry, source: A2AAgentRecord) -> Bool {
        entry.generation == entry.manager.generation &&
            entry.source.id == source.id &&
            entry.source.credentialIdentity == source.credentialIdentity &&
            entry.source.cardOpenIDConnectURL == source.cardOpenIDConnectURL &&
            A2AOIDCScopes.effective(entry.source.scopes) == A2AOIDCScopes.effective(source.scopes) &&
            entry.aliases == Set(agentAliases(source))
    }

    @discardableResult
    internal func revoke(_ credentials: A2AAgentOIDCCredentials?, metadata: A2AAgentOAuthMetadata?) -> Bool {
        guard let revocationEndpoint = metadata?.revocationEndpoint.flatMap(URL.init(string:)) else {
            // OIDC discovery does not require a revocation endpoint. There is no server-side
            // revocation to wait for in that case.
            return true
        }
        let refreshToken = credentials?.refreshToken
        let accessToken = credentials?.accessToken
        guard let token = refreshToken?.isEmpty == false ? refreshToken : accessToken,
              !token.isEmpty else { return true }

        // The public store API is synchronous. Run the checked request off the main actor and wait
        // for a definite result so a failed revocation cannot be mistaken for a successful delete.
        let result = LockedBox<Bool?>(nil)
        let semaphore = DispatchSemaphore(value: 0)
        let session = revokeSession
        Task.detached {
            let succeeded: Bool
            if let refreshToken, !refreshToken.isEmpty {
                succeeded = await AppAuthOIDCManager.revokeChecked(
                    endpoint: revocationEndpoint,
                    clientID: A2AAgentOIDCAuthManager.clientID,
                    token: refreshToken,
                    session: session
                )
            } else {
                succeeded = await AppAuthOIDCManager.revokeAccessTokenChecked(
                    endpoint: revocationEndpoint,
                    clientID: A2AAgentOIDCAuthManager.clientID,
                    accessToken: accessToken ?? "",
                    session: session
                )
            }
            result.swap(with: succeeded)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 12) == .timedOut { return false }
        return result.withValue { $0 } ?? false
    }

    internal func dropOIDCManagers(agentID: String) {
        let dropped = oidcManagers.withValue { managers -> [A2AAgentOIDCAuthManager] in
            let keys = managers.compactMap { key, entry in
                entry.manager.ownsAgentID(agentID) ? key : nil
            }
            var result: [A2AAgentOIDCAuthManager] = []
            for key in keys {
                if let entry = managers.removeValue(forKey: key) { result.append(entry.manager) }
            }
            return result
        }
        for manager in dropped { manager.cancel() }
    }

    internal func dropOIDCManagers(credentialKey: String) {
        let dropped = oidcManagers.withValue { managers -> [A2AAgentOIDCAuthManager] in
            let keys = managers.compactMap { key, _ in
                key.credentialKey == credentialKey ? key : nil
            }
            var result: [A2AAgentOIDCAuthManager] = []
            for key in keys {
                if let entry = managers.removeValue(forKey: key) { result.append(entry.manager) }
            }
            return result
        }
        for manager in dropped { manager.cancel() }
    }
}

// MARK: - OIDCManagerKey

private struct OIDCManagerEntry {
    let manager: A2AAgentOIDCAuthManager
    let source: A2AAgentRecord
    let aliases: Set<String>
    let authorizationSnapshot: A2AAuthorizationSnapshot?
    let generation: UUID
}

private nonisolated struct OIDCManagerKey: Hashable, Sendable {
    let credentialKey: String?
    let fallbackAgentID: String?

    init(_ agent: A2AAgentRecord) {
        credentialKey = agent.credentialKey
        fallbackAgentID = agent.credentialKey == nil ? agent.id : nil
    }
}

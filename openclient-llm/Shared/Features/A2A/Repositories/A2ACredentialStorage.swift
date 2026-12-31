//
//  A2ACredentialStorage.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

struct A2AOIDCMigrationEntry {
    let id: String
    let read: KeychainRead<A2AAgentOIDCCredentials>
    let metadata: A2AAgentOAuthMetadata?
}

struct A2ACredentialStorage: Sendable {
    let settingsManager: SettingsManagerProtocol
    let keychainManager: KeychainManagerProtocol
    private let refreshTasks = LockedBox<[
        RefreshKey: (id: UUID, task: Task<A2AAgentOIDCCredentials, Error>, snapshot: A2AAuthorizationSnapshot)
    ]>([:])
    private let credentialsObserver = LockedBox<(@MainActor @Sendable () -> Void)?>(nil)

    /// Names what hears that a sign-in or a refresh settled.
    func observeCredentials(_ observer: @escaping @MainActor @Sendable () -> Void) {
        credentialsObserver.withValue { $0 = observer }
    }

    /// A sign-in or a refresh settled, which may have stored, replaced or dropped a credential.
    func credentialsMayHaveChanged() {
        credentialsObserver.withValue { $0 }?()
    }

    func refreshTask(for key: RefreshKey) -> Task<A2AAgentOIDCCredentials, Error>? {
        refreshTasks.withValue { $0[key]?.task }
    }

    func reserveRefresh(
        _ key: RefreshKey,
        task: Task<A2AAgentOIDCCredentials, Error>,
        snapshot: A2AAuthorizationSnapshot
    ) -> (reservation: RefreshReservation, snapshot: A2AAuthorizationSnapshot) {
        let id = UUID()
        return refreshTasks.withValue { tasks in
            if let existing = tasks[key] {
                return (.existing(existing.task), existing.snapshot)
            }
            tasks[key] = (id, task, snapshot)
            return (.reserved(id: id, task: task), snapshot)
        }
    }

    func clearRefreshTask(_ id: UUID, for key: RefreshKey) {
        refreshTasks.withValue { tasks in
            guard tasks[key]?.id == id else { return }
            tasks.removeValue(forKey: key)
        }
        credentialsMayHaveChanged()
    }

    func migrate(agents: [A2AAgentRecord]) {
        var migrated = Set<String>()
        for agent in agents {
            guard let identity = agent.credentialIdentity,
                  let credentialKey = agent.credentialKey,
                  !migrated.contains(credentialKey) else { continue }
            migrated.insert(credentialKey)
            let group = agents.filter { $0.credentialIdentity == identity }
            if case .openIDConnect = identity.scheme {
                _ = migrateOIDCGroup(group, identity: identity, credentialKey: credentialKey)
            } else {
                _ = migrateStaticGroup(group, identity: identity, credentialKey: credentialKey)
            }
        }
    }

    func staticCredential(identity: A2ACredentialIdentity, credentialKey: String) -> A2AAgentCredential? {
        migrateStaticGroup(agentsSharing(identity), identity: identity, credentialKey: credentialKey)
    }

    func oidcCredentials(identity: A2ACredentialIdentity, credentialKey: String) -> A2AAgentOIDCCredentials? {
        migrateOIDCGroup(agentsSharing(identity), identity: identity, credentialKey: credentialKey)
    }

    func oauthMetadata(identity: A2ACredentialIdentity, credentialKey: String) -> A2AAgentOAuthMetadata? {
        if let metadata = settingsManager.getA2AAgentOAuthMetadata(agentID: credentialKey),
           metadataIsUsable(metadata, identity: identity) {
            return metadata
        }
        _ = migrateOIDCGroup(agentsSharing(identity), identity: identity, credentialKey: credentialKey)
        guard let metadata = settingsManager.getA2AAgentOAuthMetadata(agentID: credentialKey),
              metadataIsUsable(metadata, identity: identity) else { return nil }
        return metadata
    }

    func legacyIDs(
        identity: A2ACredentialIdentity,
        credentialKey: String,
        additionalAgents: [A2AAgentRecord]? = nil
    ) -> [String] {
        legacyIDsProvenance(
            identity: identity,
            credentialKey: credentialKey,
            additionalAgents: additionalAgents,
            provenanceOnly: false
        )
    }

    func legacyIDsProvenance(
        identity: A2ACredentialIdentity,
        credentialKey: String,
        additionalAgents: [A2AAgentRecord]? = nil,
        provenanceOnly: Bool
    ) -> [String] {
        let agents = settingsManager.getA2AAgents() + (additionalAgents ?? [])
        let relevant = agents.filter { $0.credentialIdentity == identity }
        let otherAliases = Set(agents.filter { $0.credentialIdentity != identity }.flatMap { agentAliases($0) })
        var ids = provenanceOnly ? [] : relevant.flatMap { agentAliases($0) }
        let provenance = allProvenance(agents)
        for item in provenance {
            guard provenanceIdentityMatches(
                item.identityKey,
                identity: identity,
                agents: agents,
                credentialKey: item.credentialKey
            ), provenanceEstablishes(
                agentID: item.agentID,
                credentialKey: item.credentialKey,
                identity: identity,
                agents: agents
            ) else { continue }
            ids.append(item.credentialKey)
            ids.append(item.agentID)
            for agent in relevant where agentAliases(agent).contains(item.agentID) {
                ids.append(agent.id)
                ids.append(agent.derivedID)
                if !provenanceOnly { ids.append(contentsOf: agentAliases(agent)) }
            }
        }
        for agent in relevant where Set(agentAliases(agent)).isDisjoint(with: otherAliases) {
            for (key, values) in agent.legacyCredentialKeySets ?? [:] {
                for value in values {
                    let established = provenanceIdentityMatches(
                        key,
                        identity: identity,
                        agents: agents,
                        credentialKey: value
                    )
                    if established {
                        ids.append(value)
                        ids.append(agent.id)
                        ids.append(agent.derivedID)
                    }
                }
            }
            for (agentID, oldKey) in agent.legacyCredentialKeys where provenanceEstablishes(
                agentID: agentID,
                credentialKey: oldKey,
                identity: identity,
                agents: agents
            ) {
                ids.append(agentID)
                ids.append(oldKey)
                ids.append(agent.id)
                ids.append(agent.derivedID)
            }
        }
        let state = settingsManager.getA2ACredentialProvenanceState()
        for (key, values) in state.retired {
            for value in values {
                guard provenanceIdentityMatches(
                    key,
                    identity: identity,
                    agents: agents,
                    credentialKey: value
                ), retiredIDHasAgentBoundProvenance(
                    id: value,
                    retiredKey: key,
                    identity: identity,
                    agents: agents
                ) else { continue }
                ids.append(value)
            }
        }
        return mergedIDs(ids).filter {
            !$0.isEmpty && $0 != credentialKey && !otherAliases.contains($0)
        }
    }

    func staticCredentialMatches(
        _ credential: A2AAgentCredential,
        identity: A2ACredentialIdentity
    ) -> Bool {
        staticCredentialIsUsable(credential, identity: identity)
    }

    func staticCredentialMatchesAtID(
        _ credential: A2AAgentCredential,
        id: String,
        identity: A2ACredentialIdentity
    ) -> Bool {
        staticCandidateIsUsable(credential, id: id, identity: identity)
    }

    func oidcCredentialMatches(
        _ credentials: A2AAgentOIDCCredentials,
        identity: A2ACredentialIdentity
    ) -> Bool {
        oidcCredentialsMatch(credentials, identity: identity)
    }

    func metadataMatches(
        _ metadata: A2AAgentOAuthMetadata,
        identity: A2ACredentialIdentity
    ) -> Bool {
        guard case .openIDConnect(let issuer, _) = identity.scheme else { return false }
        return A2AOIDCIssuer.normalized(metadata.issuer) == issuer
    }

    func agentsSharing(_ identity: A2ACredentialIdentity) -> [A2AAgentRecord] {
        settingsManager.getA2AAgents().filter { $0.credentialIdentity == identity }
    }

    private func allProvenance(_ agents: [A2AAgentRecord]) -> [A2ACredentialKeyProvenance] {
        settingsManager.getA2ACredentialProvenanceState().provenance +
            agents.flatMap { $0.legacyCredentialProvenance ?? [] }
    }

    func provenanceEstablishes(
        agentID: String,
        credentialKey: String,
        identity: A2ACredentialIdentity,
        agents: [A2AAgentRecord]
    ) -> Bool {
        let identityAgents = agents.filter { $0.credentialIdentity == identity }
        let otherAliases = Set(agents.filter { $0.credentialIdentity != identity }.flatMap { agentAliases($0) })
        let hasUnambiguousIdentityAgent = identityAgents.contains {
            Set(agentAliases($0)).isDisjoint(with: otherAliases)
        }
        guard credentialKey == identity.storageKey || hasUnambiguousIdentityAgent else { return false }
        let trustedSources = Set(identityAgents.flatMap { agentAliases($0) })
            .union([identity.storageKey])
            .subtracting(otherAliases)
        for item in allProvenance(agents)
        where item.credentialKey == credentialKey && provenanceIdentityMatches(
            item.identityKey,
            identity: identity,
            agents: agents,
            credentialKey: credentialKey
        ) {
            guard trustedSources.contains(item.agentID), trustedSources.contains(agentID) else { continue }
            if item.agentID == agentID || agentID == identity.storageKey { return true }
            if identityAgents.contains(where: { agent in
                let aliases = Set(agentAliases(agent))
                return aliases.contains(item.agentID) && aliases.contains(agentID)
            }) { return true }
        }
        for agent in identityAgents where Set(agentAliases(agent)).isDisjoint(with: otherAliases) {
            for (key, values) in agent.legacyCredentialKeySets ?? [:]
            where values.contains(credentialKey) && provenanceIdentityMatches(
                key,
                identity: identity,
                agents: agents,
                credentialKey: credentialKey
            ) {
                if agentID == identity.storageKey || agentAliases(agent).contains(agentID) {
                    return true
                }
            }
        }
        return false
    }

    private func retiredIDHasAgentBoundProvenance(
        id: String,
        retiredKey: String,
        identity: A2ACredentialIdentity,
        agents: [A2AAgentRecord]
    ) -> Bool {
        let identityAgents = agents.filter { $0.credentialIdentity == identity }
        let otherAliases = Set(agents.filter { $0.credentialIdentity != identity }.flatMap { agentAliases($0) })
        let trustedAgents = identityAgents.filter {
            Set(agentAliases($0)).isDisjoint(with: otherAliases)
        }
        guard !trustedAgents.isEmpty, !otherAliases.contains(id) else { return false }
        let trustedAliases = Set(trustedAgents.flatMap { agentAliases($0) })
            .union([identity.storageKey])
            .subtracting(otherAliases)

        for item in allProvenance(agents) {
            guard item.credentialKey == id || (item.agentID == id && item.credentialKey == retiredKey),
                  trustedAliases.contains(item.agentID),
                  provenanceIdentityMatches(
                    item.identityKey,
                    identity: identity,
                    agents: agents,
                    credentialKey: item.credentialKey
                  ),
                  provenanceEstablishes(
                    agentID: item.agentID,
                    credentialKey: item.credentialKey,
                    identity: identity,
                    agents: agents
                  ) else { continue }
            return true
        }

        for agent in trustedAgents {
            for (agentID, oldKey) in agent.legacyCredentialKeys {
                if oldKey == id && trustedAliases.contains(agentID) { return true }
            }
            for (key, values) in agent.legacyCredentialKeySets ?? [:] {
                guard values.contains(id), provenanceIdentityMatches(
                    key,
                    identity: identity,
                    agents: agents,
                    credentialKey: id
                ) else { continue }
                return true
            }
        }
        return false
    }

    private func provenanceIdentityMatches(
        _ key: String,
        identity: A2ACredentialIdentity,
        agents: [A2AAgentRecord],
        credentialKey: String? = nil
    ) -> Bool {
        if key == identity.storageKey { return true }
        guard case .openIDConnect(let issuer, let scopes) = identity.scheme,
              let credentialKey else { return false }
        let fingerprint = A2AOIDCScopes.fingerprint(scopes)
        let legacyKey = legacyOIDCIdentityKey(origin: identity.origin, issuer: issuer)
        guard key == fingerprint || key == legacyKey else { return false }
        let provenance = allProvenance(agents)
        let identityAgents = agents.filter { $0.credentialIdentity == identity }
        let otherAliases = Set(agents.filter { $0.credentialIdentity != identity }.flatMap { agentAliases($0) })
        let unambiguousIdentityAgents = identityAgents.filter {
            Set(agentAliases($0)).isDisjoint(with: otherAliases)
        }
        let identityAliases = Set(unambiguousIdentityAgents.flatMap { agentAliases($0) })
        let trustedProvenanceAgents = identityAliases.union([identity.storageKey]).subtracting(otherAliases)
        let hasCanonicalProvenance = provenance.contains {
            $0.credentialKey == credentialKey && $0.identityKey == identity.storageKey &&
                trustedProvenanceAgents.contains($0.agentID)
        }
        if hasCanonicalProvenance { return true }
        let hasLegacyProvenance = provenance.contains {
            $0.credentialKey == credentialKey && $0.identityKey == legacyKey &&
                trustedProvenanceAgents.contains($0.agentID)
        }
        let hasScopedProvenance = provenance.contains {
            $0.credentialKey == credentialKey && $0.identityKey == fingerprint &&
                trustedProvenanceAgents.contains($0.agentID)
        }
        if hasLegacyProvenance && hasScopedProvenance { return true }
        for agent in unambiguousIdentityAgents {
            let sets = agent.legacyCredentialKeySets ?? [:]
            let hasCanonicalSet = sets[identity.storageKey]?.contains(credentialKey) == true
            if hasCanonicalSet { return true }
            let hasLegacySet = sets[legacyKey]?.contains(credentialKey) == true
            let hasScopedSet = sets[fingerprint]?.contains(credentialKey) == true
            if hasLegacySet && hasScopedSet { return true }
        }
        return false
    }

    private func legacyOIDCIdentityKey(origin: String, issuer: String) -> String {
        encodedStorageKey([origin, "openIDConnect", issuer])
    }

    private func encodedStorageKey(_ components: [String]) -> String {
        components.map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }

    private func agentAliases(_ agent: A2AAgentRecord) -> [String] {
        [agent.id, agent.derivedID] + agent.legacyIDs
    }

    private func mergedIDs(_ groups: [String]...) -> [String] {
        var merged: [String] = []
        for group in groups {
            for id in group where !merged.contains(id) { merged.append(id) }
        }
        return merged
    }
}

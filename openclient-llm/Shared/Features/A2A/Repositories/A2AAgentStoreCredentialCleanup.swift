//
//  A2AAgentStoreCredentialCleanup.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/23/26.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

internal let a2aPendingDeletePrefix = "a2a.pending-delete:"
internal let a2aPendingSignOutPrefix = "a2a.pending-sign-out:"

private func isLifecycleRetryKey(_ key: String) -> Bool {
    key.hasPrefix(a2aPendingDeletePrefix) || key.hasPrefix(a2aPendingSignOutPrefix)
}

private struct A2ACleanupSnapshot {
    let id: String
    let staticRead: KeychainRead<A2AAgentCredential>
    let oidcRead: KeychainRead<A2AAgentOIDCCredentials>
    let metadataRead: SettingsRead<A2AAgentOAuthMetadata>
}

@MainActor
extension A2AAgentStore {
    @discardableResult
    func cleanupRemovedAgent(
        _ agent: A2AAgentRecord,
        remaining: [A2AAgentRecord],
        affected: [A2AAgentRecord]
    ) -> Bool {
        guard let identity = agent.credentialIdentity else {
            return discardLegacySignIn(agent: agent)
        }
        guard remaining.contains(where: { $0.credentialIdentity == identity }) else {
            let legacyAgents = affected.contains(agent) ? affected : affected + [agent]
            return discardSharedSignIn(identity: identity, legacyAgents: legacyAgents)
        }
        return cleanupExclusiveLegacyCredentials(identity: identity, removed: agent, remaining: remaining)
    }

    private func cleanupExclusiveLegacyCredentials(
        identity: A2ACredentialIdentity,
        removed: A2AAgentRecord,
        remaining: [A2AAgentRecord]
    ) -> Bool {
        let credentialKey = identity.storageKey
        let agentsForCleanup = remaining + [removed]
        guard let knownIDs = knownCredentialIDs(identity: identity, agents: agentsForCleanup) else {
            return false
        }
        let sameIdentityRemaining = remaining.filter { $0.credentialIdentity == identity }
        let remainingAliases = Set(sameIdentityRemaining.flatMap(agentAliases))
        let remainingIDs = Set(credentialStorage.legacyIDs(
            identity: identity,
            credentialKey: credentialKey,
            additionalAgents: sameIdentityRemaining
        ))
        let candidates = mergeIDs(
            agentAliases(removed),
            Array(knownIDs),
            credentialStorage.legacyIDs(
                identity: identity,
                credentialKey: credentialKey,
                additionalAgents: [removed]
            ),
            readCredentialProvenanceState()?.retired[credentialKey] ?? []
        )
        // Exclusivity is established before revocation. The transaction then revokes every OIDC
        // entry before deleting any local entry, so a failed revocation changes nothing locally.
        let exclusive = candidates.filter {
            $0 != credentialKey && !remainingAliases.contains($0) &&
                !remainingIDs.contains($0) && knownIDs.contains($0)
        }
        return cleanupIDs(
            exclusive,
            identity: identity,
            agent: nil,
            agents: agentsForCleanup,
            revokeCredentials: true,
            retryKey: credentialKey
        )
    }

    private func knownCredentialIDs(
        identity: A2ACredentialIdentity,
        agents: [A2AAgentRecord]
    ) -> Set<String>? {
        guard let state = readCredentialProvenanceState() else { return nil }
        var result = Set([identity.storageKey])
        result.formUnion(credentialStorage.legacyIDs(
            identity: identity,
            credentialKey: identity.storageKey,
            additionalAgents: agents
        ))
        result.formUnion(state.retired[identity.storageKey] ?? [])
        return result
    }

    @discardableResult
    func discardSharedSignIn(
        identity: A2ACredentialIdentity,
        legacyAgents: [A2AAgentRecord]
    ) -> Bool {
        let credentialKey = identity.storageKey
        let agents = settingsManager.getA2AAgents() + legacyAgents
        guard let knownIDs = knownCredentialIDs(identity: identity, agents: agents) else { return false }
        let ids = mergeIDs(
            [credentialKey],
            Array(knownIDs),
            credentialStorage.legacyIDs(
                identity: identity,
                credentialKey: credentialKey,
                additionalAgents: legacyAgents
            ),
            readCredentialProvenanceState()?.retired[credentialKey] ?? []
        )
        return cleanupIDs(
            ids,
            identity: identity,
            agent: nil,
            agents: agents,
            revokeCredentials: true,
            retryKey: credentialKey
        )
    }

    @discardableResult
    func discardLegacySignIn(agent: A2AAgentRecord) -> Bool {
        let ids = mergeIDs([agent.id, agent.derivedID], agent.legacyIDs)
        return cleanupIDs(
            ids,
            identity: nil,
            agent: agent,
            agents: settingsManager.getA2AAgents() + [agent],
            revokeCredentials: true,
            retryKey: agent.id
        )
    }

    /// A cleanup is a transaction: validate and revoke everything first, then delete and verify
    /// everything. Any failure restores the snapshots and leaves every id available for retry.
    private func cleanupIDs(
        _ ids: [String],
        identity: A2ACredentialIdentity?,
        agent: A2AAgentRecord?,
        agents: [A2AAgentRecord],
        revokeCredentials: Bool,
        retryKey: String
    ) -> Bool {
        let ids = mergeIDs(ids)
        guard !ids.isEmpty else { return setRetiredCredentialIDs([], for: retryKey) }
        if let identity {
            let conflicting = conflictingCleanupAliases(identity: identity, agents: agents)
            guard ids.allSatisfy({ !conflicting.contains($0) }) else {
                return failCleanup(ids, retryKey: retryKey)
            }
        }
        let snapshots = ids.map { id in
            A2ACleanupSnapshot(
                id: id,
                staticRead: keychainManager.readA2AAgentCredential(agentID: id),
                oidcRead: keychainManager.readA2AAgentOIDCCredentials(agentID: id),
                metadataRead: settingsManager.readA2AAgentOAuthMetadata(agentID: id)
            )
        }
        guard snapshots.allSatisfy({
            validateCleanupSnapshot($0, identity: identity, agent: agent, revokeCredentials: revokeCredentials)
        }) else {
            return failCleanup(ids, retryKey: retryKey)
        }

        // No local deletion occurs until every required revocation has completed successfully.
        for snapshot in snapshots {
            if case .found(let credentials) = snapshot.oidcRead {
                guard revokeCredentials,
                      case .found(let metadata) = snapshot.metadataRead,
                      revoke(credentials, metadata: metadata) else {
                    return failCleanup(ids, retryKey: retryKey)
                }
            }
        }

        var deletionStarted = false
        for snapshot in snapshots {
            deletionStarted = true
            guard deleteSnapshotCredentials(snapshot), deleteSnapshotMetadata(snapshot) else {
                if deletionStarted { _ = restoreCleanupSnapshots(snapshots) }
                return failCleanup(ids, retryKey: retryKey)
            }
        }
        guard snapshots.allSatisfy(credentialsAndMetadataAreMissing) else {
            _ = restoreCleanupSnapshots(snapshots)
            return failCleanup(ids, retryKey: retryKey)
        }
        guard setRetiredCredentialIDs([], for: retryKey) else {
            _ = restoreCleanupSnapshots(snapshots)
            return failCleanup(ids, retryKey: retryKey)
        }
        return true
    }

    private func validateCleanupSnapshot(
        _ snapshot: A2ACleanupSnapshot,
        identity: A2ACredentialIdentity?,
        agent: A2AAgentRecord?,
        revokeCredentials: Bool
    ) -> Bool {
        if case .failed = snapshot.staticRead { return false }
        if case .failed = snapshot.oidcRead { return false }
        if case .corrupt = snapshot.metadataRead { return false }
        if case .failed = snapshot.metadataRead { return false }
        if let identity {
            if case .found(let credential) = snapshot.staticRead,
               !credentialStorage.staticCredentialMatchesAtID(credential, id: snapshot.id, identity: identity) {
                return false
            }
            if case .found(let credentials) = snapshot.oidcRead {
                guard case .openIDConnect = identity.scheme,
                      credentialStorage.oidcCredentialMatches(credentials, identity: identity) else { return false }
            }
            if case .found(let metadata) = snapshot.metadataRead {
                guard case .openIDConnect = identity.scheme,
                      credentialStorage.metadataIsUsable(metadata, identity: identity) else { return false }
            }
            if revokeCredentials, case .found = snapshot.oidcRead {
                guard case .found = snapshot.metadataRead else { return false }
            }
            return true
        }
        guard let agent else {
            return staticCredentialIsAbsent(snapshot.staticRead) &&
                oidcCredentialsAreAbsent(snapshot.oidcRead) && metadataIsAbsent(snapshot.metadataRead)
        }
        return validateLegacySnapshot(snapshot, agent: agent, revokeCredentials: revokeCredentials)
    }

    private func validateLegacySnapshot(
        _ snapshot: A2ACleanupSnapshot,
        agent: A2AAgentRecord,
        revokeCredentials: Bool
    ) -> Bool {
        switch agent.authentication {
        case .none:
            return staticCredentialIsAbsent(snapshot.staticRead) &&
                oidcCredentialsAreAbsent(snapshot.oidcRead) && metadataIsAbsent(snapshot.metadataRead)
        case .apiKey, .bearerToken:
            if case .found(let credential) = snapshot.staticRead {
                guard !credential.token.isEmpty, credential.credentialKey == nil,
                      normalizedOrigin(credential.origin) == agent.endpointOrigin else { return false }
            }
            if case .found = snapshot.oidcRead { return false }
            if case .found = snapshot.metadataRead { return false }
            return true
        case .openIDConnect:
            guard let issuer = A2AOIDCIssuer.normalized(agent.cardOpenIDConnectURL ?? "") else { return false }
            if case .found(let credential) = snapshot.staticRead {
                guard !credential.token.isEmpty, credential.credentialKey == nil,
                      normalizedOrigin(credential.origin) == agent.endpointOrigin else { return false }
            }
            if case .found(let credentials) = snapshot.oidcRead {
                guard !credentials.accessToken.isEmpty,
                      normalizedOrigin(credentials.origin) == agent.endpointOrigin,
                      A2AOIDCIssuer.normalized(credentials.issuer) == issuer else { return false }
            }
            if case .found(let metadata) = snapshot.metadataRead {
                guard A2AOIDCIssuer.normalized(metadata.issuer) == issuer,
                      credentialStorage.usableURL(metadata.issuer),
                      credentialStorage.usableURL(metadata.authorizationEndpoint),
                      credentialStorage.usableURL(metadata.tokenEndpoint),
                      metadata.revocationEndpoint.map(credentialStorage.usableURL) != false else { return false }
            }
            if revokeCredentials, case .found = snapshot.oidcRead {
                guard case .found = snapshot.metadataRead else { return false }
            }
            return true
        }
    }

    private func normalizedOrigin(_ value: String) -> String? {
        guard let url = URL(string: value) else { return nil }
        let origin = A2AAgentOrigin.originString(from: url)
        return origin.isEmpty ? nil : origin
    }

    private func conflictingCleanupAliases(
        identity: A2ACredentialIdentity,
        agents: [A2AAgentRecord]
    ) -> Set<String> {
        var conflicting = Set(agents.filter { $0.credentialIdentity != identity }.flatMap(agentAliases))
        var changed = true
        while changed {
            changed = false
            for agent in agents {
                let aliases = Set(agentAliases(agent))
                guard !conflicting.isDisjoint(with: aliases), !aliases.isSubset(of: conflicting) else { continue }
                conflicting.formUnion(aliases)
                changed = true
            }
        }
        return conflicting
    }

    private func deleteSnapshotCredentials(_ snapshot: A2ACleanupSnapshot) -> Bool {
        switch snapshot.staticRead {
        case .found(let expected):
            guard case .found(let current) = keychainManager.readA2AAgentCredential(agentID: snapshot.id),
                  current == expected,
                  deleteStoredCredential(at: snapshot.id) else { return false }
        case .notFound:
            guard staticCredentialIsAbsent(keychainManager.readA2AAgentCredential(agentID: snapshot.id)) else {
                return false
            }
        case .failed:
            return false
        }
        switch snapshot.oidcRead {
        case .found(let expected):
            guard case .found(let current) = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.id),
                  current == expected,
                  deleteStoredOIDCCredentials(at: snapshot.id) else { return false }
        case .notFound:
            guard oidcCredentialsAreAbsent(keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.id)) else {
                return false
            }
        case .failed:
            return false
        }
        return true
    }

    private func deleteSnapshotMetadata(_ snapshot: A2ACleanupSnapshot) -> Bool {
        switch snapshot.metadataRead {
        case .found(let expected):
            guard case .found(let current) = settingsManager.readA2AAgentOAuthMetadata(agentID: snapshot.id),
                  current == expected,
                  settingsManager.writeA2AAgentOAuthMetadata(nil, agentID: snapshot.id) else { return false }
            return metadataIsAbsent(settingsManager.readA2AAgentOAuthMetadata(agentID: snapshot.id))
        case .notFound:
            return metadataIsAbsent(settingsManager.readA2AAgentOAuthMetadata(agentID: snapshot.id))
        case .corrupt, .failed:
            return false
        }
    }

    private func credentialsAndMetadataAreMissing(_ snapshot: A2ACleanupSnapshot) -> Bool {
        staticCredentialIsAbsent(keychainManager.readA2AAgentCredential(agentID: snapshot.id)) &&
            oidcCredentialsAreAbsent(keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.id)) &&
            metadataIsAbsent(settingsManager.readA2AAgentOAuthMetadata(agentID: snapshot.id))
    }

    private func restoreCleanupSnapshots(_ snapshots: [A2ACleanupSnapshot]) -> Bool {
        var restored = true
        for snapshot in snapshots {
            if !restoreStaticCredential(snapshot.staticRead, id: snapshot.id) { restored = false }
            if !restoreOIDCCredentials(snapshot.oidcRead, id: snapshot.id) { restored = false }
            if !restoreMetadata(snapshot.metadataRead, id: snapshot.id) { restored = false }
        }
        return restored
    }

    private func restoreStaticCredential(
        _ original: KeychainRead<A2AAgentCredential>,
        id: String
    ) -> Bool {
        let current = keychainManager.readA2AAgentCredential(agentID: id)
        switch original {
        case .found(let expected):
            if case .found(let value) = current, value == expected { return true }
            guard staticCredentialIsAbsent(current),
                  keychainManager.setA2AAgentCredential(expected, agentID: id),
                  case .found(let stored) = keychainManager.readA2AAgentCredential(agentID: id),
                  stored == expected else { return false }
            return true
        case .notFound:
            return staticCredentialIsAbsent(current)
        case .failed:
            return false
        }
    }

    private func restoreOIDCCredentials(
        _ original: KeychainRead<A2AAgentOIDCCredentials>,
        id: String
    ) -> Bool {
        let current = keychainManager.readA2AAgentOIDCCredentials(agentID: id)
        switch original {
        case .found(let expected):
            if case .found(let value) = current, value == expected { return true }
            guard oidcCredentialsAreAbsent(current),
                  keychainManager.setA2AAgentOIDCCredentials(expected, agentID: id),
                  case .found(let stored) = keychainManager.readA2AAgentOIDCCredentials(agentID: id),
                  stored == expected else { return false }
            return true
        case .notFound:
            return oidcCredentialsAreAbsent(current)
        case .failed:
            return false
        }
    }

    private func restoreMetadata(
        _ original: SettingsRead<A2AAgentOAuthMetadata>,
        id: String
    ) -> Bool {
        let current = settingsManager.readA2AAgentOAuthMetadata(agentID: id)
        switch original {
        case .found(let expected):
            if case .found(let value) = current, value == expected { return true }
            guard metadataIsAbsent(current),
                  settingsManager.writeA2AAgentOAuthMetadata(expected, agentID: id),
                  case .found(let stored) = settingsManager.readA2AAgentOAuthMetadata(agentID: id),
                  stored == expected else { return false }
            return true
        case .notFound:
            return metadataIsAbsent(current)
        case .corrupt, .failed:
            return false
        }
    }

    private func failCleanup(_ ids: [String], retryKey: String) -> Bool {
        guard var state = readCredentialProvenanceState() else { return false }
        var retained = Set(state.retired[retryKey] ?? [])
        retained.formUnion(ids)
        state.retired[retryKey] = Array(retained)
        guard settingsManager.writeA2ACredentialProvenanceState(state),
              case .found(let stored) = settingsManager.readA2ACredentialProvenanceState(),
              stored == state else { return false }
        return false
    }

    private func staticCredentialIsAbsent(_ read: KeychainRead<A2AAgentCredential>) -> Bool {
        if case .notFound = read { return true }
        return false
    }

    private func oidcCredentialsAreAbsent(_ read: KeychainRead<A2AAgentOIDCCredentials>) -> Bool {
        if case .notFound = read { return true }
        return false
    }

    private func metadataIsAbsent(_ read: SettingsRead<A2AAgentOAuthMetadata>) -> Bool {
        if case .notFound = read { return true }
        return false
    }

    // MARK: - Persistent retry operations

    internal func markAgentDeletionPending(agentID: String, notificationID: String) -> Bool {
        setRetiredCredentialIDs([notificationID], for: a2aPendingDeletePrefix + agentID)
    }

    internal func markSignOutRetry(for agent: A2AAgentRecord) -> Bool {
        let ids = mergeIDs([agent.id, agent.derivedID], agent.legacyIDs, [agent.credentialKey].compactMap { $0 })
        if let identity = agent.credentialIdentity {
            return setRetiredCredentialIDs(ids, for: a2aPendingSignOutPrefix + "identity:" + identity.storageKey)
        }
        return setRetiredCredentialIDs(ids, for: a2aPendingSignOutPrefix + "legacy:" + agent.id)
    }

    internal func clearSignOutRetry(for agent: A2AAgentRecord) -> Bool {
        if let identity = agent.credentialIdentity {
            return setRetiredCredentialIDs([], for: a2aPendingSignOutPrefix + "identity:" + identity.storageKey)
        }
        return setRetiredCredentialIDs([], for: a2aPendingSignOutPrefix + "legacy:" + agent.id)
    }

    private func pendingAgentDeletions() -> [(id: String, notificationID: String)]? {
        guard let state = readCredentialProvenanceState() else { return nil }
        return state.retired.compactMap { key, values in
            guard key.hasPrefix(a2aPendingDeletePrefix), let notificationID = values.first else { return nil }
            return (String(key.dropFirst(a2aPendingDeletePrefix.count)), notificationID)
        }.sorted { $0.id < $1.id }
    }

    private func pendingSignOutOperations() -> [(key: String, ids: [String])]? {
        guard let state = readCredentialProvenanceState() else { return nil }
        return state.retired.compactMap { key, ids in
            guard key.hasPrefix(a2aPendingSignOutPrefix) else { return nil }
            return (key, ids)
        }.sorted { $0.key < $1.key }
    }

    internal func processPendingAgentDeletions(agents input: [A2AAgentRecord]) -> [A2AAgentRecord] {
        guard let operations = pendingAgentDeletions() else { return input }
        var agents = input
        for operation in operations {
            guard let agent = agents.record(named: operation.id) else { continue }
            let remaining = agents.filter { $0.id != agent.id }
            let affected = agent.credentialIdentity.map { identity in
                agents.filter { $0.credentialIdentity == identity }
            } ?? [agent]
            guard persistAgents(remaining, previous: agents) else { continue }
            if cleanupRemovedAgent(agent, remaining: remaining, affected: affected) {
                _ = setRetiredCredentialIDs([], for: a2aPendingDeletePrefix + operation.id)
                NotificationCenter.default.post(name: .a2aAgentDidDelete, object: operation.notificationID)
                agents = remaining
            } else {
                _ = persistAgents(agents, previous: remaining)
            }
        }
        return agents
    }

    internal func processPendingSignOuts(agents: [A2AAgentRecord]) {
        guard let operations = pendingSignOutOperations() else { return }
        for operation in operations {
            if operation.key.hasPrefix(a2aPendingSignOutPrefix + "identity:") {
                let credentialKey = String(operation.key.dropFirst((a2aPendingSignOutPrefix + "identity:").count))
                guard let agent = agents.first(where: { $0.credentialKey == credentialKey }),
                      let identity = agent.credentialIdentity else { continue }
                let affected = agents.filter { $0.credentialIdentity == identity }
                if discardSharedSignIn(identity: identity, legacyAgents: affected) {
                    _ = setRetiredCredentialIDs([], for: operation.key)
                }
            } else if operation.key.hasPrefix(a2aPendingSignOutPrefix + "legacy:") {
                let agentID = String(operation.key.dropFirst((a2aPendingSignOutPrefix + "legacy:").count))
                guard let agent = agents.record(named: agentID), agent.credentialIdentity == nil else { continue }
                if discardLegacySignIn(agent: agent) {
                    _ = setRetiredCredentialIDs([], for: operation.key)
                }
            }
        }
    }

    /// Ordinary retired ids are retried only when no record still owns the shared key. Pending
    /// delete/sign-out operations have their own retry path and are never handled a second time.
    @discardableResult
    func retryRetiredCredentialCleanups(agents: [A2AAgentRecord]) -> Bool {
        guard let deletes = pendingAgentDeletions(), deletes.isEmpty,
              let signOuts = pendingSignOutOperations(), signOuts.isEmpty,
              let state = readCredentialProvenanceState() else { return false }
        var succeeded = true
        for (credentialKey, ids) in state.retired where !isLifecycleRetryKey(credentialKey) {
            if agents.contains(where: { $0.credentialKey == credentialKey }) { continue }
            if let agent = agents.first(where: {
                $0.credentialIdentity == nil && agentAliases($0).contains(credentialKey)
            }) {
                if !discardLegacySignIn(agent: agent) { succeeded = false }
                continue
            }
            // Without an identity or a record, only entries proven absent may be retired. A found
            // credential is retained rather than deleting an unknown or different identity's token.
            if !cleanupIDs(
                ids,
                identity: nil,
                agent: nil,
                agents: agents,
                revokeCredentials: true,
                retryKey: credentialKey
            ) { succeeded = false }
        }
        return succeeded
    }
}

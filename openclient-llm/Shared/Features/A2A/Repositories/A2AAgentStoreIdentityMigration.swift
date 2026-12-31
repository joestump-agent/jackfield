//
//  A2AAgentStoreIdentityMigration.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/23/26.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

private struct IdentityMigrationSnapshot {
    let oldStatic: KeychainRead<A2AAgentCredential>
    let oldOIDC: KeychainRead<A2AAgentOIDCCredentials>
    let newStatic: KeychainRead<A2AAgentCredential>
    let newOIDC: KeychainRead<A2AAgentOIDCCredentials>
    let oldMetadata: SettingsRead<A2AAgentOAuthMetadata>
    let newMetadata: SettingsRead<A2AAgentOAuthMetadata>
}

@MainActor
extension A2AAgentStore {
    /// Moves all identity data as one local transaction. Destination credentials and metadata are
    /// verified before any source is deleted; the record-list commit is the final step. Any failure
    /// restores the snapshot and returns false rather than leaving a half-migrated identity. When
    /// the source and the destination both hold a sign-in, the destination's is kept, because
    /// every record that shares the identity already reads it.
    func moveIdentityData(from oldID: String, to newID: String, commit: () -> Bool) -> Bool {
        guard oldID != newID else { return commit() }
        let snapshot = IdentityMigrationSnapshot(
            oldStatic: keychainManager.readA2AAgentCredential(agentID: oldID),
            oldOIDC: keychainManager.readA2AAgentOIDCCredentials(agentID: oldID),
            newStatic: keychainManager.readA2AAgentCredential(agentID: newID),
            newOIDC: keychainManager.readA2AAgentOIDCCredentials(agentID: newID),
            oldMetadata: settingsManager.readA2AAgentOAuthMetadata(agentID: oldID),
            newMetadata: settingsManager.readA2AAgentOAuthMetadata(agentID: newID)
        )
        guard !hasFailedRead(snapshot) else { return false }

        guard stageCredential(from: oldID, to: newID, snapshot: snapshot),
              stageOIDCCredentials(from: oldID, to: newID, snapshot: snapshot),
              stageMetadata(from: oldID, to: newID, snapshot: snapshot),
              deleteSourceCredential(from: oldID, snapshot: snapshot),
              deleteSourceOIDCCredentials(from: oldID, snapshot: snapshot),
              clearSourceMetadata(from: oldID, snapshot: snapshot),
              commit() else {
            _ = restoreIdentityData(oldID: oldID, newID: newID, snapshot: snapshot)
            return false
        }
        dropOIDCManagers(agentID: oldID)
        return true
    }

    /// Compatibility for callers that only need the credential/metadata move. Store record writes
    /// use the committing form above so a failed record write also rolls the move back.
    func moveIdentityData(from oldID: String, to newID: String) -> Bool {
        moveIdentityData(from: oldID, to: newID, commit: { true })
    }

    private func hasFailedRead(_ snapshot: IdentityMigrationSnapshot) -> Bool {
        if case .failed = snapshot.oldStatic { return true }
        if case .failed = snapshot.oldOIDC { return true }
        if case .failed = snapshot.newStatic { return true }
        if case .failed = snapshot.newOIDC { return true }
        if case .corrupt = snapshot.oldMetadata { return true }
        if case .failed = snapshot.oldMetadata { return true }
        if case .corrupt = snapshot.newMetadata { return true }
        if case .failed = snapshot.newMetadata { return true }
        return false
    }

    private func stageCredential(
        from oldID: String,
        to newID: String,
        snapshot: IdentityMigrationSnapshot
    ) -> Bool {
        switch snapshot.oldStatic {
        case .notFound:
            return true
        case .failed:
            return false
        case .found(let credential):
            switch snapshot.newStatic {
            case .found(let existing) where existing == credential:
                return true
            case .found:
                return true
            case .failed:
                return false
            case .notFound:
                guard keychainManager.setA2AAgentCredential(credential, agentID: newID) else {
                    return false
                }
                return staticCredentialMatches(at: newID, expected: credential)
            }
        }
    }

    private func stageOIDCCredentials(
        from oldID: String,
        to newID: String,
        snapshot: IdentityMigrationSnapshot
    ) -> Bool {
        switch snapshot.oldOIDC {
        case .notFound:
            return true
        case .failed:
            return false
        case .found(let credentials):
            switch snapshot.newOIDC {
            case .found(let existing) where existing == credentials:
                return true
            case .found:
                return true
            case .failed:
                return false
            case .notFound:
                guard keychainManager.setA2AAgentOIDCCredentials(credentials, agentID: newID) else {
                    return false
                }
                return oidcCredentialsMatch(at: newID, expected: credentials)
            }
        }
    }

    private func stageMetadata(
        from oldID: String,
        to newID: String,
        snapshot: IdentityMigrationSnapshot
    ) -> Bool {
        switch snapshot.oldMetadata {
        case .notFound:
            return true
        case .corrupt, .failed:
            return false
        case .found(let metadata):
            switch snapshot.newMetadata {
            case .found(let existing) where existing == metadata:
                return true
            case .found:
                return true
            case .corrupt, .failed:
                return false
            case .notFound:
                guard settingsManager.writeA2AAgentOAuthMetadata(metadata, agentID: newID) else {
                    return false
                }
                guard case .found(let stored) = settingsManager.readA2AAgentOAuthMetadata(agentID: newID),
                      stored == metadata else { return false }
                return true
            }
        }
    }

    private func deleteSourceCredential(
        from oldID: String,
        snapshot: IdentityMigrationSnapshot
    ) -> Bool {
        guard case .found(let credential) = snapshot.oldStatic else { return true }
        guard staticCredentialMatches(at: oldID, expected: credential) else { return false }
        return deleteStoredCredential(at: oldID)
    }

    private func deleteSourceOIDCCredentials(
        from oldID: String,
        snapshot: IdentityMigrationSnapshot
    ) -> Bool {
        guard case .found(let credentials) = snapshot.oldOIDC else { return true }
        guard oidcCredentialsMatch(at: oldID, expected: credentials) else { return false }
        return deleteStoredOIDCCredentials(at: oldID)
    }

    private func clearSourceMetadata(
        from oldID: String,
        snapshot: IdentityMigrationSnapshot
    ) -> Bool {
        switch snapshot.oldMetadata {
        case .notFound:
            if case .notFound = settingsManager.readA2AAgentOAuthMetadata(agentID: oldID) { return true }
            return false
        case .corrupt, .failed:
            return false
        case .found(let metadata):
            guard case .found(let current) = settingsManager.readA2AAgentOAuthMetadata(agentID: oldID),
                  current == metadata else { return false }
            guard settingsManager.writeA2AAgentOAuthMetadata(nil, agentID: oldID) else { return false }
            if case .notFound = settingsManager.readA2AAgentOAuthMetadata(agentID: oldID) { return true }
            return false
        }
    }

    private func staticCredentialMatches(at agentID: String, expected: A2AAgentCredential) -> Bool {
        if case .found(let actual) = keychainManager.readA2AAgentCredential(agentID: agentID) {
            return actual == expected
        }
        return false
    }

    private func oidcCredentialsMatch(at agentID: String, expected: A2AAgentOIDCCredentials) -> Bool {
        if case .found(let actual) = keychainManager.readA2AAgentOIDCCredentials(agentID: agentID) {
            return actual == expected
        }
        return false
    }

    @discardableResult
    private func restoreIdentityData(
        oldID: String,
        newID: String,
        snapshot: IdentityMigrationSnapshot
    ) -> Bool {
        var restored = true
        if !restoreStaticCredential(at: oldID, original: snapshot.oldStatic) { restored = false }
        if !restoreStaticCredential(at: newID, original: snapshot.newStatic) { restored = false }
        if !restoreOIDCCredentials(at: oldID, original: snapshot.oldOIDC) { restored = false }
        if !restoreOIDCCredentials(at: newID, original: snapshot.newOIDC) { restored = false }
        if !restoreMetadata(snapshot.oldMetadata, agentID: oldID) { restored = false }
        if !restoreMetadata(snapshot.newMetadata, agentID: newID) { restored = false }
        return restored
    }

    private func restoreStaticCredential(
        at agentID: String,
        original: KeychainRead<A2AAgentCredential>
    ) -> Bool {
        switch original {
        case .found(let credential):
            guard keychainManager.setA2AAgentCredential(credential, agentID: agentID) else { return false }
            return staticCredentialMatches(at: agentID, expected: credential)
        case .notFound:
            return deleteStoredCredential(at: agentID)
        case .failed:
            return false
        }
    }

    private func restoreOIDCCredentials(
        at agentID: String,
        original: KeychainRead<A2AAgentOIDCCredentials>
    ) -> Bool {
        switch original {
        case .found(let credentials):
            guard keychainManager.setA2AAgentOIDCCredentials(credentials, agentID: agentID) else {
                return false
            }
            return oidcCredentialsMatch(at: agentID, expected: credentials)
        case .notFound:
            return deleteStoredOIDCCredentials(at: agentID)
        case .failed:
            return false
        }
    }

    private func restoreMetadata(
        _ original: SettingsRead<A2AAgentOAuthMetadata>,
        agentID: String
    ) -> Bool {
        switch original {
        case .found(let metadata):
            guard settingsManager.writeA2AAgentOAuthMetadata(metadata, agentID: agentID) else { return false }
            guard case .found(let stored) = settingsManager.readA2AAgentOAuthMetadata(agentID: agentID),
                  stored == metadata else { return false }
            return true
        case .notFound:
            guard settingsManager.writeA2AAgentOAuthMetadata(nil, agentID: agentID) else { return false }
            if case .notFound = settingsManager.readA2AAgentOAuthMetadata(agentID: agentID) { return true }
            return false
        case .corrupt, .failed:
            return false
        }
    }

    func rekeyed(_ agent: A2AAgentRecord, to derivedID: String) -> A2AAgentRecord {
        guard let identityKey = agent.credentialKey else {
            return copy(agent, id: derivedID, legacyIDs: mergeIDs(agent.legacyIDs, [agent.id]))
        }
        let oldCredentialKey = agent.legacyCredentialKeys[agent.id] ?? agent.id
        let item = A2ACredentialKeyProvenance(
            agentID: agent.id,
            credentialKey: oldCredentialKey,
            identityKey: identityKey
        )
        var keys = agent.legacyCredentialKeys
        keys[agent.id] = oldCredentialKey
        var sets = agent.legacyCredentialKeySets ?? [:]
        sets[identityKey, default: []] = mergeIDs(sets[identityKey] ?? [], [oldCredentialKey])
        var provenance = agent.legacyCredentialProvenance ?? []
        if !provenance.contains(item) { provenance.append(item) }
        return copy(
            agent,
            id: derivedID,
            legacyIDs: mergeIDs(agent.legacyIDs, [agent.id]),
            legacyCredentialKeys: keys,
            legacyCredentialKeySets: sets,
            legacyCredentialProvenance: provenance
        )
    }

    func copy(
        _ agent: A2AAgentRecord,
        id: String,
        legacyIDs: [String],
        additionalAgents: [A2AAgentRecord] = [],
        legacyCredentialKeys: [String: String]? = nil,
        legacyCredentialKeySets: [String: [String]]? = nil,
        legacyCredentialProvenance: [A2ACredentialKeyProvenance]? = nil
    ) -> A2AAgentRecord {
        let sources = [agent] + additionalAgents
        var keys: [String: String] = [:]
        var sets: [String: [String]] = [:]
        var provenance: [A2ACredentialKeyProvenance] = []
        for source in sources {
            for (agentID, credentialKey) in source.legacyCredentialKeys { keys[agentID] = credentialKey }
            for (identityKey, values) in source.legacyCredentialKeySets ?? [:] {
                sets[identityKey, default: []] = mergeIDs(sets[identityKey] ?? [], values)
            }
            for item in source.legacyCredentialProvenance ?? [] where !provenance.contains(item) {
                provenance.append(item)
            }
        }
        return A2AAgentRecord(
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
            legacyIDs: legacyIDs.filter { $0 != id },
            legacyCredentialKeys: legacyCredentialKeys ?? keys,
            legacyCredentialKeySets: legacyCredentialKeySets ?? sets,
            legacyCredentialProvenance: legacyCredentialProvenance ?? provenance
        )
    }

    func mergeIDs(_ groups: [String]...) -> [String] {
        var merged: [String] = []
        for group in groups {
            for id in group where !merged.contains(id) {
                merged.append(id)
            }
        }
        return merged
    }

    @discardableResult
    func save(_ agent: A2AAgentRecord) async -> A2AAgentRecord {
        await afterEarlierChanges { await self.saveNow(agent) }
    }

    private func saveNow(_ agent: A2AAgentRecord) async -> A2AAgentRecord {
        let agents = refreshAgents()
        defer { publishSnapshot() }
        let replaced = agents.first {
            $0.id == agent.derivedID || $0.id == agent.id || $0.legacyIDs.contains(agent.id)
        }
        let preservesSignIn = replaced?.sharesSignIn(with: agent) ?? true
        let sameCredentialIdentity = replaced?.credentialIdentity == agent.credentialIdentity
        let anotherRecordSharesIdentity = replaced.map { old in
            agents.contains { $0.id != old.id && $0.credentialIdentity == old.credentialIdentity }
        } ?? false
        let tokenChoiceChanged = replaced.map {
            $0.authentication == .openIDConnect && $0.signInToken != agent.signInToken
        } ?? false
        // A token-only replacement can discard the old sign-in only when no other record still
        // uses the same credential identity. Otherwise the credentials are shared and must move
        // with the re-keyed record rather than being deleted.
        let dropTokenOnlySignIn = tokenChoiceChanged && sameCredentialIdentity && !anotherRecordSharesIdentity
        let affected = replaced.map { old in
            agents.filter { $0.credentialIdentity == old.credentialIdentity }
        } ?? []

        func withReplaced(_ record: A2AAgentRecord) -> A2AAgentRecord {
            guard let replaced else { return record }
            return copyPreservingSignIn(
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
        func finishSave(_ saved: A2AAgentRecord, remaining: [A2AAgentRecord]) async -> A2AAgentRecord {
            await finishSaving(
                saved,
                remaining: remaining,
                agents: agents,
                replaced: replaced,
                dropTokenOnlySignIn: dropTokenOnlySignIn,
                affected: affected
            )
        }
        func currentRecord(fallback: A2AAgentRecord) -> A2AAgentRecord {
            let current = settingsManager.getA2AAgents()
            return current.record(named: agent.id) ?? current.record(named: agent.derivedID) ??
                replaced ?? fallback
        }

        let rekeyedRecord = agent.id == agent.derivedID ? agent : rekeyedPreservingSignIn(agent, to: agent.derivedID)
        let saved = withReplaced(rekeyedRecord)
        let needsMove = agent.id != agent.derivedID &&
            (preservesSignIn || (sameCredentialIdentity && anotherRecordSharesIdentity))
        if needsMove {
            let finalAgents = agentsReplacing(saved)
            let destination = agent.credentialKey ?? agent.derivedID
            let moved = moveIdentityData(from: agent.id, to: destination, commit: {
                persistAgents(finalAgents, previous: agents)
            })
            if moved {
                return await finishSave(saved, remaining: finalAgents)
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
            return await finishSave(fallback, remaining: fallbackAgents)
        }

        let finalAgents = agentsReplacing(saved)
        guard persistAgents(finalAgents, previous: agents) else {
            let current = settingsManager.getA2AAgents()
            reconcileOIDCManagers(agents: current)
            return currentRecord(fallback: saved)
        }
        return await finishSave(saved, remaining: finalAgents)
    }

    private func finishSaving(
        _ saved: A2AAgentRecord,
        remaining: [A2AAgentRecord],
        agents: [A2AAgentRecord],
        replaced: A2AAgentRecord?,
        dropTokenOnlySignIn: Bool,
        affected: [A2AAgentRecord]
    ) async -> A2AAgentRecord {
        if let replaced {
            let identityChanged = replaced.credentialIdentity != saved.credentialIdentity
            let shouldDropTokenOnly = dropTokenOnlySignIn &&
                replaced.credentialIdentity == saved.credentialIdentity &&
                !remaining.contains {
                    $0.id != saved.id && $0.credentialIdentity == replaced.credentialIdentity
                }
            if identityChanged || shouldDropTokenOnly {
                // The new record is durable before the old sign-in is touched. If revocation or
                // cleanup fails, restore the old record rather than reporting a successful
                // replacement. A shared identity is never cleaned up just because its token
                // choice changed.
                let cleanup: A2ACredentialCleanup?
                if identityChanged {
                    cleanup = removalCleanup(replaced, remaining: remaining, affected: affected)
                } else if let identity = replaced.credentialIdentity {
                    cleanup = sharedSignInCleanup(identity: identity, legacyAgents: affected)
                } else {
                    cleanup = legacySignInCleanup(agent: replaced)
                }
                guard await end(cleanup, of: affected) else {
                    // A data reset may have emptied the list while the server answered.
                    if settingsManager.getA2AAgents() == remaining {
                        _ = persistAgents(agents, previous: remaining)
                    }
                    let current = settingsManager.getA2AAgents()
                    reconcileOIDCManagers(agents: current)
                    return current.record(named: replaced.id) ?? replaced
                }
            }
        }
        credentialStorage.migrate(agents: remaining)
        reconcileOIDCManagers(agents: remaining)
        return saved
    }
}

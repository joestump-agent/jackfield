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
    /// restores the snapshot and returns false rather than leaving a half-migrated identity.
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
        guard !hasFailedRead(snapshot), !hasConflictingCredentials(snapshot),
              !hasConflictingMetadata(snapshot) else { return false }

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

    private func hasConflictingCredentials(_ snapshot: IdentityMigrationSnapshot) -> Bool {
        if case .found(let old) = snapshot.oldStatic,
           case .found(let new) = snapshot.newStatic, old != new { return true }
        if case .found(let old) = snapshot.oldOIDC,
           case .found(let new) = snapshot.newOIDC, old != new { return true }
        return false
    }

    private func hasConflictingMetadata(_ snapshot: IdentityMigrationSnapshot) -> Bool {
        switch (snapshot.oldMetadata, snapshot.newMetadata) {
        case (.found(let old), .found(let new)): return old != new
        default: return false
        }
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
            case .found, .failed:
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
            case .found, .failed:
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
            case .found, .corrupt, .failed:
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
}

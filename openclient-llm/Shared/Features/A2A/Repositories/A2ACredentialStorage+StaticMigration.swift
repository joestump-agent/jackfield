//
//  A2ACredentialStorage+StaticMigration.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension A2ACredentialStorage {
    func migrateStaticGroup(
        _ agents: [A2AAgentRecord],
        identity: A2ACredentialIdentity,
        credentialKey: String
    ) -> A2AAgentCredential? {
        let ids = legacyIDsProvenance(
            identity: identity,
            credentialKey: credentialKey,
            additionalAgents: agents,
            provenanceOnly: true
        )
        let entries = ids.map { id in
            (id: id, read: keychainManager.readA2AAgentCredential(agentID: id))
        }
        let canonicalRead = keychainManager.readA2AAgentCredential(agentID: credentialKey)
        var readFailed = false
        for entry in entries {
            if case .failed = entry.read { readFailed = true }
        }
        if case .failed = canonicalRead { readFailed = true }
        let validEntries = entries.compactMap { entry -> (String, A2AAgentCredential)? in
            guard case .found(let credential) = entry.read,
                  staticCandidateIsUsable(credential, id: entry.id, identity: identity) else { return nil }
            return (entry.id, credential)
        }
        if case .found(let canonical) = canonicalRead,
           staticCredentialIsUsable(canonical, identity: identity) {
            if !readFailed {
                let duplicates = entries.compactMap { entry -> (String, A2AAgentCredential)? in
                    guard case .found(let credential) = entry.read, credential == canonical else { return nil }
                    return (entry.id, credential)
                }
                cleanupStaticDuplicates(
                    destinationID: credentialKey,
                    destination: canonical,
                    candidates: duplicates
                )
            }
            return canonical
        }
        if readFailed { return unambiguousStaticFallback(validEntries) }
        guard distinctStaticCredentials(validEntries).count == 1,
              let selected = validEntries.first else { return nil }
        let selectedCredential = selected.1
        guard staticReadMatches(
            keychainManager.readA2AAgentCredential(agentID: credentialKey),
            canonicalRead
        ), staticReadMatches(
            keychainManager.readA2AAgentCredential(agentID: selected.0),
            .found(selected.1)
        ) else {
            return selectedCredential
        }
        let promoted = A2AAgentCredential(
            token: selectedCredential.token,
            origin: selectedCredential.origin,
            credentialKey: credentialKey
        )
        guard keychainManager.setA2AAgentCredential(promoted, agentID: credentialKey) else {
            return selectedCredential
        }
        guard case .found(let written) = keychainManager.readA2AAgentCredential(agentID: credentialKey),
              written == promoted else {
            return selectedCredential
        }
        let duplicates = validEntries.filter { $0.1 == selectedCredential }
        cleanupStaticDuplicates(
            destinationID: credentialKey,
            destination: promoted,
            candidates: duplicates
        )
        if case .found(let current) = keychainManager.readA2AAgentCredential(agentID: credentialKey),
           staticCredentialIsUsable(current, identity: identity) {
            return current
        }
        return unambiguousStaticFallback(validEntries)
    }

    private func cleanupStaticDuplicates(
        destinationID: String,
        destination: A2AAgentCredential,
        candidates: [(String, A2AAgentCredential)]
    ) {
        for (id, credential) in candidates where id != destinationID {
            guard case .found(let currentDestination) = keychainManager.readA2AAgentCredential(agentID: destinationID),
                  currentDestination == destination else { return }
            guard case .found(let current) = keychainManager.readA2AAgentCredential(agentID: id),
                  current == credential else { continue }
            keychainManager.deleteA2AAgentCredential(agentID: id)
        }
    }
}

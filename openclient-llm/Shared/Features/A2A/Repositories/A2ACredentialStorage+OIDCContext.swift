//
//  A2ACredentialStorage+OIDCContext.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension A2ACredentialStorage {
    func oidcCredentialContext(
        identity: A2ACredentialIdentity,
        credentialKey: String
    ) -> A2AOIDCCredentialContext? {
        let agents = agentsSharing(identity)
        guard let credentials = migrateOIDCGroup(
            agents,
            identity: identity,
            credentialKey: credentialKey
        ) else { return nil }
        let canonicalMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: credentialKey)
        if case .found(let current) = keychainManager.readA2AAgentOIDCCredentials(agentID: credentialKey),
           current == credentials,
           oidcCredentialsAreUsable(current, identity: identity, metadata: canonicalMetadata) {
            let metadata: A2AAgentOAuthMetadata?
            if let canonicalMetadata, metadataIsUsable(canonicalMetadata, identity: identity) {
                metadata = canonicalMetadata
            } else {
                metadata = nil
            }
            return A2AOIDCCredentialContext(
                credentials: current,
                storageKey: credentialKey,
                metadata: metadata,
                metadataKey: credentialKey
            )
        }
        let ids = legacyIDsProvenance(
            identity: identity,
            credentialKey: credentialKey,
            additionalAgents: agents,
            provenanceOnly: true
        )
        var contexts: [A2AOIDCCredentialContext] = []
        for id in ids {
            let read = keychainManager.readA2AAgentOIDCCredentials(agentID: id)
            guard case .found(let current) = read, current == credentials else { continue }
            let entry = A2AOIDCMigrationEntry(
                id: id,
                read: read,
                metadata: settingsManager.getA2AAgentOAuthMetadata(agentID: id)
            )
            let metadata = metadataForPromotion(
                entry,
                canonicalMetadata: canonicalMetadata,
                identity: identity
            )
            guard oidcCredentialsAreUsable(current, identity: identity, metadata: metadata) else { continue }
            let metadataKey: String
            if let sourceMetadata = entry.metadata,
               sourceMetadata == metadata,
               metadataIsUsable(sourceMetadata, identity: identity) {
                metadataKey = id
            } else if let canonicalMetadata,
                      canonicalMetadata == metadata,
                      metadataIsUsable(canonicalMetadata, identity: identity) {
                metadataKey = credentialKey
            } else {
                metadataKey = id
            }
            contexts.append(A2AOIDCCredentialContext(
                credentials: current,
                storageKey: id,
                metadata: metadata,
                metadataKey: metadataKey
            ))
        }
        guard let first = contexts.first else { return nil }
        guard contexts.allSatisfy({
            $0.credentials == first.credentials && $0.metadata == first.metadata
        }) else { return nil }
        return first
    }
}

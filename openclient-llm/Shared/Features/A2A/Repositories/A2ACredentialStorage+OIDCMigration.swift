//
//  A2ACredentialStorage+OIDCMigration.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

private struct OIDCMigrationPromotionContext {
    let selected: A2AOIDCMigrationEntry
    let selectedCredentials: A2AAgentOIDCCredentials
    let validEntries: [A2AOIDCMigrationEntry]
    let canonicalRead: KeychainRead<A2AAgentOIDCCredentials>
    let canonicalMetadata: A2AAgentOAuthMetadata?
    let promotionMetadata: A2AAgentOAuthMetadata?
    let expectedMetadata: A2AAgentOAuthMetadata?
    let identity: A2ACredentialIdentity
    let credentialKey: String
}

private struct OIDCCanonicalMigrationContext {
    let entries: [A2AOIDCMigrationEntry]
    let canonical: A2AAgentOIDCCredentials
    let destinationID: String
    let destinationMetadata: A2AAgentOAuthMetadata?
    let identity: A2ACredentialIdentity
    let readFailed: Bool
}

private struct OIDCMigrationSelectionContext {
    let selected: A2AOIDCMigrationEntry
    let validEntries: [A2AOIDCMigrationEntry]
    let canonicalRead: KeychainRead<A2AAgentOIDCCredentials>
    let canonicalMetadata: A2AAgentOAuthMetadata?
    let identity: A2ACredentialIdentity
    let credentialKey: String
}

extension A2ACredentialStorage {
    func migrateOIDCGroup(
        _ agents: [A2AAgentRecord],
        identity: A2ACredentialIdentity,
        credentialKey: String
    ) -> A2AAgentOIDCCredentials? {
        let ids = legacyIDsProvenance(
            identity: identity,
            credentialKey: credentialKey,
            additionalAgents: agents,
            provenanceOnly: true
        )
        let entries = oidcMigrationEntries(ids)
        let canonicalRead = keychainManager.readA2AAgentOIDCCredentials(agentID: credentialKey)
        let canonicalMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: credentialKey)
        let readFailed = oidcMigrationReadFailed(entries: entries, canonicalRead: canonicalRead)
        if let canonical = usableCanonicalOIDCCredentials(
            canonicalRead,
            identity: identity,
            metadata: canonicalMetadata
        ) {
            if !readFailed, !hasConflictingUsableOIDCMetadata(
                entries,
                credentials: canonical,
                canonicalMetadata: canonicalMetadata,
                identity: identity
            ) {
                let cleaned = cleanupCanonicalOIDCDuplicates(OIDCCanonicalMigrationContext(
                    entries: entries,
                    canonical: canonical,
                    destinationID: credentialKey,
                    destinationMetadata: canonicalMetadata,
                    identity: identity,
                    readFailed: readFailed
                ))
                if !cleaned { return nil }
            }
            return canonical
        }
        let validEntries = usableOIDCMigrationEntries(
            entries,
            identity: identity,
            canonicalMetadata: canonicalMetadata
        )
        if let selected = selectedOIDCMigrationEntry(validEntries),
           case .found(let selectedCredentials) = selected.read,
           hasConflictingUsableOIDCMetadata(
            validEntries,
            credentials: selectedCredentials,
            canonicalMetadata: canonicalMetadata,
            identity: identity
           ) {
            return nil
        }
        if readFailed { return unambiguousOIDCFallback(validEntries) }
        guard let selected = selectedOIDCMigrationEntry(validEntries) else { return nil }
        return promoteOIDCCredentials(OIDCMigrationSelectionContext(
            selected: selected,
            validEntries: validEntries,
            canonicalRead: canonicalRead,
            canonicalMetadata: canonicalMetadata,
            identity: identity,
            credentialKey: credentialKey
        ))
    }

    /// The sign-in `migrateOIDCGroup` would answer with, read without promoting or removing an
    /// entry, and whether an entry could not be read.
    func peekOIDCCredentials(
        identity: A2ACredentialIdentity
    ) -> (credentials: A2AAgentOIDCCredentials?, readFailed: Bool) {
        let canonicalRead = keychainManager.readA2AAgentOIDCCredentials(agentID: identity.storageKey)
        let canonicalMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: identity.storageKey)
        if let canonical = usableCanonicalOIDCCredentials(
            canonicalRead, identity: identity, metadata: canonicalMetadata
        ) {
            return (canonical, false)
        }
        let entries = oidcMigrationEntries(legacyIDsProvenance(
            identity: identity, credentialKey: identity.storageKey, provenanceOnly: true
        ))
        let readFailed = oidcMigrationReadFailed(entries: entries, canonicalRead: canonicalRead)
        let usable = usableOIDCMigrationEntries(entries, identity: identity, canonicalMetadata: canonicalMetadata)
        guard let selected = selectedOIDCMigrationEntry(usable),
              case .found(let credentials) = selected.read,
              !hasConflictingUsableOIDCMetadata(
                usable, credentials: credentials, canonicalMetadata: canonicalMetadata, identity: identity
              ) else { return (nil, readFailed) }
        return (credentials, readFailed)
    }

    private func hasConflictingUsableOIDCMetadata(
        _ entries: [A2AOIDCMigrationEntry],
        credentials: A2AAgentOIDCCredentials,
        canonicalMetadata: A2AAgentOAuthMetadata?,
        identity: A2ACredentialIdentity
    ) -> Bool {
        var metadataValues: [A2AAgentOAuthMetadata] = []
        if let canonicalMetadata, metadataIsUsable(canonicalMetadata, identity: identity) {
            metadataValues.append(canonicalMetadata)
        }
        for entry in entries {
            guard case .found(let value) = entry.read, value == credentials,
                  let metadata = entry.metadata,
                  metadataIsUsable(metadata, identity: identity) else { continue }
            if !metadataValues.contains(metadata) { metadataValues.append(metadata) }
        }
        guard let first = metadataValues.first else { return false }
        return metadataValues.contains { $0 != first }
    }

    private func oidcMigrationEntries(_ ids: [String]) -> [A2AOIDCMigrationEntry] {
        ids.map { id in
            A2AOIDCMigrationEntry(
                id: id,
                read: keychainManager.readA2AAgentOIDCCredentials(agentID: id),
                metadata: settingsManager.getA2AAgentOAuthMetadata(agentID: id)
            )
        }
    }

    private func oidcMigrationReadFailed(
        entries: [A2AOIDCMigrationEntry],
        canonicalRead: KeychainRead<A2AAgentOIDCCredentials>
    ) -> Bool {
        var readFailed = false
        for entry in entries {
            if case .failed = entry.read { readFailed = true }
        }
        if case .failed = canonicalRead { readFailed = true }
        return readFailed
    }

    private func usableCanonicalOIDCCredentials(
        _ read: KeychainRead<A2AAgentOIDCCredentials>,
        identity: A2ACredentialIdentity,
        metadata: A2AAgentOAuthMetadata?
    ) -> A2AAgentOIDCCredentials? {
        guard case .found(let canonical) = read,
              oidcCredentialsAreUsable(canonical, identity: identity, metadata: metadata) else {
            return nil
        }
        return canonical
    }

    private func cleanupCanonicalOIDCDuplicates(
        _ context: OIDCCanonicalMigrationContext
    ) -> Bool {
        guard !context.readFailed else { return false }
        let duplicates = context.entries.compactMap { entry -> A2AOIDCMigrationEntry? in
            guard case .found(let credentials) = entry.read, credentials == context.canonical else { return nil }
            return entry
        }
        return cleanupOIDCDuplicates(
            destinationID: context.destinationID,
            destination: context.canonical,
            destinationMetadata: context.destinationMetadata,
            identity: context.identity,
            candidates: duplicates
        )
    }

    private func usableOIDCMigrationEntries(
        _ entries: [A2AOIDCMigrationEntry],
        identity: A2ACredentialIdentity,
        canonicalMetadata: A2AAgentOAuthMetadata?
    ) -> [A2AOIDCMigrationEntry] {
        entries.compactMap { entry -> A2AOIDCMigrationEntry? in
            guard case .found(let credentials) = entry.read,
                  oidcCandidateIsUsable(
                    credentials,
                    entry: entry,
                    identity: identity,
                    canonicalMetadata: canonicalMetadata
                  ) else { return nil }
            return entry
        }
    }

    private func selectedOIDCMigrationEntry(
        _ entries: [A2AOIDCMigrationEntry]
    ) -> A2AOIDCMigrationEntry? {
        guard distinctOIDCCredentials(entries).count == 1,
              let selected = entries.first,
              case .found = selected.read else { return nil }
        return selected
    }

    private func promoteOIDCCredentials(
        _ context: OIDCMigrationSelectionContext
    ) -> A2AAgentOIDCCredentials? {
        guard case .found(let selectedCredentials) = context.selected.read else { return nil }
        if hasConflictingUsableOIDCMetadata(
            context.validEntries,
            credentials: selectedCredentials,
            canonicalMetadata: context.canonicalMetadata,
            identity: context.identity
        ) {
            return nil
        }
        let promotionMetadata = metadataForPromotion(
            context.selected,
            canonicalMetadata: context.canonicalMetadata,
            identity: context.identity
        )
        guard oidcMigrationSourceUnchanged(
            selected: context.selected,
            selectedCredentials: selectedCredentials,
            canonicalRead: context.canonicalRead,
            canonicalMetadata: context.canonicalMetadata,
            credentialKey: context.credentialKey
        ) else {
            guard oidcReadMatches(
                keychainManager.readA2AAgentOIDCCredentials(agentID: context.selected.id),
                selectedCredentials
            ), settingsManager.getA2AAgentOAuthMetadata(agentID: context.selected.id) == context.selected.metadata else {
                return nil
            }
            return selectedCredentials
        }
        let expectedMetadata = promotionMetadata ?? context.canonicalMetadata
        return writeOIDCMigration(OIDCMigrationPromotionContext(
            selected: context.selected,
            selectedCredentials: selectedCredentials,
            validEntries: context.validEntries,
            canonicalRead: context.canonicalRead,
            canonicalMetadata: context.canonicalMetadata,
            promotionMetadata: promotionMetadata,
            expectedMetadata: expectedMetadata,
            identity: context.identity,
            credentialKey: context.credentialKey
        ))
    }

    private func oidcMigrationSourceUnchanged(
        selected: A2AOIDCMigrationEntry,
        selectedCredentials: A2AAgentOIDCCredentials,
        canonicalRead: KeychainRead<A2AAgentOIDCCredentials>,
        canonicalMetadata: A2AAgentOAuthMetadata?,
        credentialKey: String
    ) -> Bool {
        guard oidcReadMatches(
            keychainManager.readA2AAgentOIDCCredentials(agentID: credentialKey),
            credentialValue(canonicalRead)
        ), oidcReadMatches(
            keychainManager.readA2AAgentOIDCCredentials(agentID: selected.id),
            selectedCredentials
        ), settingsManager.getA2AAgentOAuthMetadata(agentID: credentialKey) == canonicalMetadata,
        settingsManager.getA2AAgentOAuthMetadata(agentID: selected.id) == selected.metadata else {
            return false
        }
        return true
    }

    private func writeOIDCMigration(_ context: OIDCMigrationPromotionContext) -> A2AAgentOIDCCredentials? {
        guard writeOIDCMigrationMetadata(context) else { return unambiguousOIDCFallback(context.validEntries) }
        guard oidcMigrationStateUnchangedAfterMetadata(context) else {
            restoreOIDCMigrationMetadataIfUnchanged(context)
            return unambiguousOIDCFallback(context.validEntries)
        }
        guard writeOIDCCredentialsAndVerify(context) else { return unambiguousOIDCFallback(context.validEntries) }
        return finishOIDCMigration(context)
    }

    private func expectedOIDCMetadataIsUsable(_ context: OIDCMigrationPromotionContext) -> Bool {
        guard let metadata = context.expectedMetadata else { return true }
        return metadataIsUsable(metadata, identity: context.identity)
    }

    private func writeOIDCMigrationMetadata(_ context: OIDCMigrationPromotionContext) -> Bool {
        guard let promotionMetadata = context.promotionMetadata,
              promotionMetadata != context.canonicalMetadata else { return true }
        settingsManager.setA2AAgentOAuthMetadata(promotionMetadata, agentID: context.credentialKey)
        guard settingsManager.getA2AAgentOAuthMetadata(agentID: context.credentialKey) == promotionMetadata,
              metadataIsUsable(promotionMetadata, identity: context.identity) else {
            restoreMigrationMetadata(
                context.canonicalMetadata,
                expected: promotionMetadata,
                credentialKey: context.credentialKey
            )
            return false
        }
        return true
    }

    private func oidcMigrationStateUnchangedAfterMetadata(
        _ context: OIDCMigrationPromotionContext
    ) -> Bool {
        guard settingsManager.getA2AAgentOAuthMetadata(agentID: context.credentialKey) == context.expectedMetadata,
              oidcReadMatches(
                keychainManager.readA2AAgentOIDCCredentials(agentID: context.credentialKey),
                credentialValue(context.canonicalRead)
              ), oidcReadMatches(
                keychainManager.readA2AAgentOIDCCredentials(agentID: context.selected.id),
                context.selectedCredentials
              ), settingsManager.getA2AAgentOAuthMetadata(agentID: context.selected.id) == context.selected.metadata else {
                return false
              }
        return true
    }

    private func restoreOIDCMigrationMetadataIfUnchanged(_ context: OIDCMigrationPromotionContext) {
        if oidcReadMatches(
            keychainManager.readA2AAgentOIDCCredentials(agentID: context.credentialKey),
            credentialValue(context.canonicalRead)
        ) {
            restoreMigrationMetadata(
                context.canonicalMetadata,
                expected: context.expectedMetadata,
                credentialKey: context.credentialKey
            )
        }
    }

    private func writeOIDCCredentialsAndVerify(_ context: OIDCMigrationPromotionContext) -> Bool {
        guard keychainManager.setA2AAgentOIDCCredentials(
            context.selectedCredentials,
            agentID: context.credentialKey
        ) else {
            restoreOIDCMigrationMetadataIfUnchanged(context)
            return false
        }
        guard case .found(let current) = keychainManager.readA2AAgentOIDCCredentials(
            agentID: context.credentialKey
        ), current == context.selectedCredentials,
        settingsManager.getA2AAgentOAuthMetadata(agentID: context.credentialKey) == context.expectedMetadata,
        expectedOIDCMetadataIsUsable(context),
        oidcCredentialsAreUsable(
            current,
            identity: context.identity,
            metadata: context.expectedMetadata
        ),
        oidcReadMatches(
            keychainManager.readA2AAgentOIDCCredentials(agentID: context.selected.id),
            context.selectedCredentials
        ),
        settingsManager.getA2AAgentOAuthMetadata(agentID: context.selected.id) == context.selected.metadata else {
            restoreOIDCMigrationMetadataIfUnchanged(context)
            return false
        }
        return true
    }

    private func finishOIDCMigration(_ context: OIDCMigrationPromotionContext) -> A2AAgentOIDCCredentials? {
        let duplicates = context.validEntries.filter { entry in
            guard case .found(let credentials) = entry.read else { return false }
            return credentials == context.selectedCredentials
        }
        guard cleanupOIDCDuplicates(
            destinationID: context.credentialKey,
            destination: context.selectedCredentials,
            destinationMetadata: context.expectedMetadata,
            identity: context.identity,
            candidates: duplicates
        ) else {
            return unambiguousOIDCFallback(context.validEntries)
        }
        guard case .found(let current) = keychainManager.readA2AAgentOIDCCredentials(
            agentID: context.credentialKey
        ), current == context.selectedCredentials,
        settingsManager.getA2AAgentOAuthMetadata(agentID: context.credentialKey) == context.expectedMetadata,
        expectedOIDCMetadataIsUsable(context),
        oidcCredentialsAreUsable(
            current,
            identity: context.identity,
            metadata: context.expectedMetadata
        ) else {
            return unambiguousOIDCFallback(context.validEntries)
        }
        return context.selectedCredentials
    }

    private func cleanupOIDCDuplicates(
        destinationID: String,
        destination: A2AAgentOIDCCredentials,
        destinationMetadata: A2AAgentOAuthMetadata?,
        identity: A2ACredentialIdentity,
        candidates: [A2AOIDCMigrationEntry]
    ) -> Bool {
        for candidate in candidates where candidate.id != destinationID {
            guard case .found(let currentDestination) = keychainManager.readA2AAgentOIDCCredentials(
                agentID: destinationID
            ), currentDestination == destination,
            settingsManager.getA2AAgentOAuthMetadata(agentID: destinationID) == destinationMetadata else {
                return false
            }
            guard case .found(let current) = keychainManager.readA2AAgentOIDCCredentials(agentID: candidate.id),
                  case .found(let expected) = candidate.read,
                  current == expected,
                  settingsManager.getA2AAgentOAuthMetadata(agentID: candidate.id) == candidate.metadata else {
                return false
            }
            keychainManager.deleteA2AAgentOIDCCredentials(agentID: candidate.id)
            guard case .notFound = keychainManager.readA2AAgentOIDCCredentials(agentID: candidate.id) else {
                return false
            }
            if let sourceMetadata = candidate.metadata,
               sourceMetadata == destinationMetadata,
               let destinationMetadata,
               metadataIsUsable(destinationMetadata, identity: identity) {
                guard settingsManager.getA2AAgentOAuthMetadata(agentID: candidate.id) == sourceMetadata else {
                    return false
                }
                settingsManager.setA2AAgentOAuthMetadata(nil, agentID: candidate.id)
                guard settingsManager.getA2AAgentOAuthMetadata(agentID: candidate.id) == nil else { return false }
            }
        }
        return true
    }

    private func restoreMigrationMetadata(
        _ metadata: A2AAgentOAuthMetadata?,
        expected: A2AAgentOAuthMetadata?,
        credentialKey: String
    ) {
        guard settingsManager.getA2AAgentOAuthMetadata(agentID: credentialKey) == expected else { return }
        settingsManager.setA2AAgentOAuthMetadata(metadata, agentID: credentialKey)
    }
}

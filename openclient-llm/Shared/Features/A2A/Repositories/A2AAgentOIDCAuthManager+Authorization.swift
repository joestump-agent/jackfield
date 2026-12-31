//
//  A2AAgentOIDCAuthManager+Authorization.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import Foundation

@MainActor extension A2AAgentOIDCAuthManager {
    func makeAuthorizationSnapshot() throws -> A2AAuthorizationSnapshot {
        let key = flowCredentialKey
        let read = keychainManager.readA2AAgentOIDCCredentials(agentID: key)
        let credentials: A2AAgentOIDCCredentials?
        var readFailed = false
        switch read {
        case .found(let value):
            credentials = value
        case .notFound:
            credentials = nil
        case .failed:
            credentials = nil
            readFailed = true
        }
        return try makeAuthorizationSnapshot(
            credentials: credentials,
            metadata: settingsManager.getA2AAgentOAuthMetadata(agentID: key),
            credentialReadFailed: readFailed,
            storageKey: key,
            metadataKey: key
        )
    }

    func makeAuthorizationSnapshot(
        credentials: A2AAgentOIDCCredentials?,
        metadata: A2AAgentOAuthMetadata?,
        credentialReadFailed: Bool,
        storageKey: String? = nil,
        metadataKey: String? = nil
    ) throws -> A2AAuthorizationSnapshot {
        try ensureOperationActive()
        guard let identity = agent.credentialIdentity,
              case .openIDConnect(let issuer, _) = identity.scheme,
              let credentialKey = agent.credentialKey,
              let rawDiscoveryURL = agent.cardOpenIDConnectURL,
              let normalizedIssuer = A2AOIDCIssuer.normalized(rawDiscoveryURL),
              normalizedIssuer == issuer,
              let origin = agent.endpointOrigin, !origin.isEmpty else {
            throw A2AError.authenticationRequired
        }
        return A2AAuthorizationSnapshot(
            generation: generation,
            credentialKey: credentialKey,
            identity: identity,
            scopes: A2AOIDCScopes.effective(agent.scopes),
            discoveryURL: rawDiscoveryURL,
            origin: origin,
            credentials: credentials,
            metadata: metadata,
            credentialReadFailed: credentialReadFailed,
            storageKey: storageKey,
            metadataKey: metadataKey
        )
    }

    func validateSnapshot(
        _ snapshot: A2AAuthorizationSnapshot,
        allowOwnRecordLegacyID: Bool = false
    ) throws {
        try validateSnapshotBinding(snapshot, allowOwnRecordLegacyID: allowOwnRecordLegacyID)
        guard !snapshot.credentialReadFailed else { throw A2AError.authenticationRequired }
        guard settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey) == snapshot.metadata else {
            throw CancellationError()
        }
        let read = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
        if case .failed = read { throw A2AError.authenticationRequired }
        guard oidcReadMatches(read, snapshot.credentials) else { throw CancellationError() }
    }

    /// Checks the identity and the actual entries named by a snapshot before any operation uses
    /// them. A canonical key is always the identity's storage key. A legacy key is accepted only
    /// when the storage layer can prove that it belongs to this same identity.
    func validateSnapshotBinding(
        _ snapshot: A2AAuthorizationSnapshot,
        allowOwnRecordLegacyID: Bool = false
    ) throws {
        try ensureOperationActive(generation: snapshot.generation)
        let agents: [A2AAgentRecord]
        switch settingsManager.readA2AAgents() {
        case .found(let stored):
            agents = stored
        case .notFound, .corrupt, .failed:
            throw A2AError.authenticationRequired
        }
        guard snapshot.credentialKey == snapshot.identity.storageKey,
              snapshot.origin == snapshot.identity.origin,
              currentIdentityMatches(snapshot.identity, credentialKey: snapshot.credentialKey, in: agents) else {
            throw CancellationError()
        }
        guard case .openIDConnect(let issuer, let scopes) = snapshot.identity.scheme,
              let discoveryURL = URL(string: snapshot.discoveryURL),
              A2AOIDCDiscovery.isSecureTransport(discoveryURL),
              A2AOIDCIssuer.normalized(snapshot.discoveryURL) == issuer,
              A2AOIDCScopes.canonical(snapshot.scopes) == scopes else {
            throw A2AError.authenticationRequired
        }

        let provenancedLegacyIDs = Set(credentialStorage.legacyIDsProvenance(
            identity: snapshot.identity,
            credentialKey: snapshot.credentialKey,
            additionalAgents: agents,
            provenanceOnly: true
        ))
        let usesOwnRecordLegacyID = allowOwnRecordLegacyID
            && agent.id != snapshot.credentialKey
            && snapshot.storageKey == agent.id
            && snapshot.metadataKey == agent.id
            && !provenancedLegacyIDs.contains(agent.id)
            && agents.contains(where: {
                $0.id == agent.id &&
                $0.credentialIdentity == snapshot.identity &&
                $0.credentialKey == snapshot.credentialKey
            })
        let storageKeyIsAllowed = snapshot.storageKey == snapshot.credentialKey
            || provenancedLegacyIDs.contains(snapshot.storageKey)
            || usesOwnRecordLegacyID
        let metadataKeyIsAllowed = snapshot.metadataKey == snapshot.credentialKey
            || provenancedLegacyIDs.contains(snapshot.metadataKey)
            || usesOwnRecordLegacyID
        guard storageKeyIsAllowed, metadataKeyIsAllowed else {
            throw CancellationError()
        }
        if usesOwnRecordLegacyID {
            let canonical = try makeAuthorizationSnapshot()
            guard !canonical.credentialReadFailed,
                  canonical.credentials == nil,
                  case .notFound = settingsManager.readA2AAgentOAuthMetadata(
                      agentID: snapshot.credentialKey
                  ) else {
                throw CancellationError()
            }
        }

        if let metadata = snapshot.metadata {
            guard metadataIsUsableForSnapshot(metadata, identity: snapshot.identity) else {
                throw A2AError.authenticationRequired
            }
        }
        if let credentials = snapshot.credentials,
           !credentialStorage.oidcCredentialsMatch(credentials, identity: snapshot.identity) {
            throw A2AError.authenticationRequired
        }
    }

    func validateStoredOIDCEntries(
        identity: A2ACredentialIdentity,
        credentialKey: String
    ) throws {
        let agents = settingsManager.getA2AAgents()
        let legacyIDs = credentialStorage.legacyIDsProvenance(
            identity: identity,
            credentialKey: credentialKey,
            additionalAgents: agents,
            provenanceOnly: true
        )
        for id in Set([credentialKey] + legacyIDs) {
            if let metadata = settingsManager.getA2AAgentOAuthMetadata(agentID: id) {
                guard metadataIsUsableForSnapshot(metadata, identity: identity) else {
                    throw A2AError.authenticationRequired
                }
            }
        }
    }

    func validateCredentialsSnapshot(
        _ snapshot: A2AAuthorizationSnapshot,
        expectedMetadata: A2AAgentOAuthMetadata?
    ) throws {
        try validateSnapshotBinding(snapshot)
        if let expectedMetadata {
            guard metadataIsUsableForSnapshot(expectedMetadata, identity: snapshot.identity) else {
                throw A2AError.authenticationRequired
            }
        }
        guard settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey) == expectedMetadata else {
            throw CancellationError()
        }
        let read = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
        if case .failed = read { throw A2AError.authenticationRequired }
        guard oidcReadMatches(read, snapshot.credentials) else { throw CancellationError() }
    }

    func commitAuthorization(
        snapshot: A2AAuthorizationSnapshot,
        configuration: A2AOIDCConfiguration,
        tokens: AppAuthOIDCTokenSet,
        metadata: A2AAgentOAuthMetadata
    ) throws {
        // Everything that will be persisted is validated before the first write. In particular,
        // an insecure or foreign metadata document must not leave a half-written sign-in behind.
        try validateSnapshot(snapshot)
        try validateConfiguration(configuration, snapshot: snapshot, metadata: metadata)
        var newCredentials = A2AAgentOIDCCredentials(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            expirationDate: tokens.expirationDate,
            origin: snapshot.origin,
            issuer: configuration.issuer.absoluteString
        )
        // Only who the sign-in is for is kept from the ID token, never the token itself.
        newCredentials.principal = A2AOIDCPrincipal.label(fromIDToken: tokens.idToken)
        try validateUpdatedCredentials(newCredentials, snapshot: snapshot, metadata: metadata)

        let previousMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey)
        guard previousMetadata == snapshot.metadata else { throw CancellationError() }
        let previousRead = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
        if case .failed = previousRead { throw A2AError.authenticationRequired }
        guard oidcReadMatches(previousRead, snapshot.credentials) else { throw CancellationError() }
        let previousCredentials: A2AAgentOIDCCredentials?
        if case .found(let value) = previousRead {
            previousCredentials = value
        } else {
            previousCredentials = nil
        }

        // Metadata is written and verified first. If this verification fails, credentials have
        // not been written yet and there is no credential half-commit to repair.
        if previousMetadata != metadata {
            settingsManager.setA2AAgentOAuthMetadata(metadata, agentID: snapshot.metadataKey)
            let currentMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey)
            guard currentMetadata == metadata else {
                if currentMetadata == previousMetadata { throw A2AError.authenticationRequired }
                throw CancellationError()
            }
        }

        do {
            try validateCredentialsSnapshot(snapshot, expectedMetadata: metadata)
        } catch {
            // The metadata write may have succeeded. Restore it only while the credential entry
            // still has the exact value from which this commit started.
            let currentRead = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
            if oidcReadMatches(currentRead, snapshot.credentials) {
                restoreMetadata(previousMetadata, expected: metadata, credentialKey: snapshot.metadataKey)
            }
            throw error
        }

        guard keychainManager.setA2AAgentOIDCCredentials(newCredentials, agentID: snapshot.storageKey) else {
            let current = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
            if case .failed = current { throw A2AError.authenticationRequired }
            if !oidcReadMatches(current, snapshot.credentials) { throw CancellationError() }
            restoreMetadata(previousMetadata, expected: metadata, credentialKey: snapshot.metadataKey)
            throw A2AError.authenticationRequired
        }

        // Read both entries together. A token-only check is not sufficient: a concurrent writer
        // may have changed the refresh token, expiration, origin, issuer, or metadata.
        let verification = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
        let finalMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey)
        guard case .found(let written) = verification,
              written == newCredentials,
              finalMetadata == metadata else {
            rollbackAuthorization(
                snapshot: snapshot,
                previousCredentials: previousCredentials,
                previousMetadata: previousMetadata,
                expectedCredentials: newCredentials,
                expectedMetadata: metadata
            )
            if case .failed = verification { throw A2AError.authenticationRequired }
            if case .found = verification { throw CancellationError() }
            throw A2AError.authenticationRequired
        }
        do {
            try validateUpdatedCredentials(written, snapshot: snapshot, metadata: metadata)
        } catch {
            rollbackAuthorization(
                snapshot: snapshot,
                previousCredentials: previousCredentials,
                previousMetadata: previousMetadata,
                expectedCredentials: newCredentials,
                expectedMetadata: metadata
            )
            throw error
        }
    }

    func validateConfiguration(
        _ configuration: A2AOIDCConfiguration,
        snapshot: A2AAuthorizationSnapshot,
        metadata: A2AAgentOAuthMetadata
    ) throws {
        guard case .openIDConnect(let issuer, _) = snapshot.identity.scheme,
              let issuerURL = URL(string: configuration.issuer.absoluteString),
              A2AOIDCDiscovery.isSecureTransport(issuerURL),
              A2AOIDCIssuer.normalized(configuration.issuer.absoluteString) == issuer,
              A2AOIDCDiscovery.isSecureTransport(configuration.authorizationEndpoint),
              A2AOIDCDiscovery.isSecureTransport(configuration.tokenEndpoint),
              metadataIsUsableForSnapshot(metadata, identity: snapshot.identity),
              metadataMatchesConfiguration(metadata, configuration: configuration) else {
            throw A2AError.invalidResponse
        }
        if let revocationEndpoint = configuration.revocationEndpoint,
           !A2AOIDCDiscovery.isSecureTransport(revocationEndpoint) {
            throw A2AError.invalidResponse
        }
    }

    private func metadataMatchesConfiguration(
        _ metadata: A2AAgentOAuthMetadata,
        configuration: A2AOIDCConfiguration
    ) -> Bool {
        guard metadata.issuer == configuration.issuer.absoluteString,
              metadata.authorizationEndpoint == configuration.authorizationEndpoint.absoluteString,
              metadata.tokenEndpoint == configuration.tokenEndpoint.absoluteString else { return false }
        switch (metadata.revocationEndpoint, configuration.revocationEndpoint) {
        case (nil, nil): return true
        case let (metadataURL?, configurationURL?):
            return metadataURL == configurationURL.absoluteString
        default: return false
        }
    }

    func metadataIsUsableForSnapshot(
        _ metadata: A2AAgentOAuthMetadata,
        identity: A2ACredentialIdentity
    ) -> Bool {
        guard credentialStorage.metadataIsUsable(metadata, identity: identity) else { return false }
        let values = [metadata.issuer, metadata.authorizationEndpoint, metadata.tokenEndpoint]
            + (metadata.revocationEndpoint.map { [$0] } ?? [])
        return values.allSatisfy { value in
            guard let url = URL(string: value) else { return false }
            return A2AOIDCDiscovery.isSecureTransport(url)
        }
    }

    func validateUpdatedCredentials(
        _ credentials: A2AAgentOIDCCredentials,
        snapshot: A2AAuthorizationSnapshot,
        metadata: A2AAgentOAuthMetadata
    ) throws {
        guard metadataIsUsableForSnapshot(metadata, identity: snapshot.identity),
              credentialStorage.oidcCredentialsAreUsable(
                credentials,
                identity: snapshot.identity,
                metadata: metadata
              ),
              credentialStorage.oidcCredentialsMatch(credentials, identity: snapshot.identity) else {
            throw A2AError.authenticationRequired
        }
    }

    /// Restores only values that still exactly match this commit's expected writes. A newer
    /// credential or metadata value is a conflict and is never overwritten by compensation.
    func rollbackAuthorization(
        snapshot: A2AAuthorizationSnapshot,
        previousCredentials: A2AAgentOIDCCredentials?,
        previousMetadata: A2AAgentOAuthMetadata?,
        expectedCredentials: A2AAgentOIDCCredentials,
        expectedMetadata: A2AAgentOAuthMetadata
    ) {
        let credentialRead = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
        if case .failed = credentialRead { return }
        let currentMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey)
        if case .found(let current) = credentialRead, current == expectedCredentials {
            restoreCredentials(
                previousCredentials,
                expected: expectedCredentials,
                storageKey: snapshot.storageKey
            )
        }
        if currentMetadata == expectedMetadata {
            restoreMetadata(previousMetadata, expected: expectedMetadata, credentialKey: snapshot.metadataKey)
        }
    }

    func restoreCredentials(
        _ credentials: A2AAgentOIDCCredentials?,
        expected: A2AAgentOIDCCredentials,
        storageKey: String
    ) {
        guard case .found(let current) = keychainManager.readA2AAgentOIDCCredentials(agentID: storageKey),
              current == expected else { return }
        if let credentials {
            _ = keychainManager.setA2AAgentOIDCCredentials(credentials, agentID: storageKey)
        } else {
            keychainManager.deleteA2AAgentOIDCCredentials(agentID: storageKey)
        }
    }

    private func restoreMetadata(
        _ metadata: A2AAgentOAuthMetadata?,
        expected: A2AAgentOAuthMetadata?,
        credentialKey: String
    ) {
        guard settingsManager.getA2AAgentOAuthMetadata(agentID: credentialKey) == expected else { return }
        settingsManager.setA2AAgentOAuthMetadata(metadata, agentID: credentialKey)
    }

    func ensureOperationActive(generation expectedGeneration: UUID? = nil) throws {
        if Task.isCancelled || invalidated { throw CancellationError() }
        if let expectedGeneration, generation != expectedGeneration { throw CancellationError() }
    }

    func currentIdentityMatches(_ identity: A2ACredentialIdentity, credentialKey: String) -> Bool {
        guard case .found(let agents) = settingsManager.readA2AAgents() else { return false }
        return currentIdentityMatches(identity, credentialKey: credentialKey, in: agents)
    }

    func currentIdentityMatches(
        _ identity: A2ACredentialIdentity,
        credentialKey: String,
        in agents: [A2AAgentRecord]
    ) -> Bool {
        var aliases = Set([agent.id, agent.derivedID] + agent.legacyIDs)
        var owners: [A2AAgentRecord] = []
        var changed = true
        while changed {
            changed = false
            // Walk to a fixed point: a conflicting record can share an alias with another
            // owner rather than with this manager directly.
            for record in agents {
                let recordAliases = Set([record.id, record.derivedID] + record.legacyIDs)
                guard !aliases.isDisjoint(with: recordAliases), !owners.contains(record) else { continue }
                owners.append(record)
                aliases.formUnion(recordAliases)
                changed = true
            }
        }
        // One matching owner is not enough when an alias is shared. Every owner in the
        // transitive alias component must agree on both identity and canonical credential key.
        return !owners.isEmpty && owners.allSatisfy {
            $0.credentialIdentity == identity && $0.credentialKey == credentialKey
        }
    }

    func oidcReadMatches(
        _ read: KeychainRead<A2AAgentOIDCCredentials>,
        _ expected: A2AAgentOIDCCredentials?
    ) -> Bool {
        switch (read, expected) {
        case (.found(let current), .some(let value)): return current == value
        case (.notFound, .none): return true
        default: return false
        }
    }

    static func isRejectedRefreshError(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == OIDOAuthTokenErrorDomain else { return false }
        let rejections: [OIDErrorCodeOAuthToken] = [.invalidGrant, .invalidClient, .unauthorizedClient]
        return rejections.contains(where: { $0.rawValue == nsError.code })
    }

    func signIn() async throws {
        defer { credentialStorage.credentialsMayHaveChanged() }
        try ensureOperationActive()
        try await ensureSignInAuthorization()

        let snapshot = try makeAuthorizationSnapshot()
        guard !snapshot.credentialReadFailed else { throw A2AError.authenticationRequired }
        guard let discoveryURL = URL(string: snapshot.discoveryURL),
              A2AOIDCDiscovery.isSecureTransport(discoveryURL) else {
            throw A2AError.invalidURL
        }
        try validateSnapshot(snapshot)
        let configuration: A2AOIDCConfiguration
        do {
            configuration = try await discovery.discoverConfiguration(discoveryURL: discoveryURL)
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated || generation != snapshot.generation {
                throw CancellationError()
            }
            throw error
        }
        try validateSnapshot(snapshot)
        guard let discoveredIssuer = A2AOIDCIssuer.normalized(configuration.issuer.absoluteString),
              case .openIDConnect(let issuer, _) = snapshot.identity.scheme,
              discoveredIssuer == issuer else {
            throw A2AError.invalidResponse
        }

        let metadata = A2AAgentOAuthMetadata(
            issuer: configuration.issuer.absoluteString,
            authorizationEndpoint: configuration.authorizationEndpoint.absoluteString,
            tokenEndpoint: configuration.tokenEndpoint.absoluteString,
            revocationEndpoint: configuration.revocationEndpoint?.absoluteString
        )
        try validateConfiguration(configuration, snapshot: snapshot, metadata: metadata)
        let request = AppAuthOIDCAuthorizationRequest(
            authorizationEndpoint: configuration.authorizationEndpoint,
            tokenEndpoint: configuration.tokenEndpoint,
            issuer: configuration.issuer,
            clientID: Self.clientID,
            redirectURL: Self.redirectURL,
            scopes: requestedScopes(supported: configuration.scopesSupported)
        )
        let tokens: AppAuthOIDCTokenSet
        do {
            tokens = try await oidcManager.authorize(
                request,
                credentialKey: snapshot.credentialKey,
                generation: snapshot.generation
            )
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated || generation != snapshot.generation {
                throw CancellationError()
            }
            throw error
        }
        try validateSnapshot(snapshot)
        do {
            if agent.signInToken == .idToken {
                try commitAuthorizationWithIDToken(
                    snapshot: snapshot,
                    configuration: configuration,
                    tokens: tokens,
                    metadata: metadata
                )
            } else {
                try commitAuthorization(snapshot: snapshot, configuration: configuration, tokens: tokens, metadata: metadata)
            }
            try ensureOperationActive(generation: snapshot.generation)
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated || generation != snapshot.generation {
                throw CancellationError()
            }
            throw error
        }
    }

    private func ensureSignInAuthorization() async throws {
        do {
            _ = try await validAccessToken()
            try ensureOperationActive()
            return
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated {
                throw CancellationError()
            }
            if let a2aError = error as? A2AError, a2aError == .authenticationRequired {
                try ensureOperationActive()
            } else {
                throw error
            }
        }
    }
}

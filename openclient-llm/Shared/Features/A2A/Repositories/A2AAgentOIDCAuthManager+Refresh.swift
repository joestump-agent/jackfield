//
//  A2AAgentOIDCAuthManager+Refresh.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import Foundation

@MainActor extension A2AAgentOIDCAuthManager {
    /// Builds the credentials a refresh stores. One stored sign-in serves every agent that shares
    /// it, whatever token each is sent, so a refresh keeps the ID token the entry already holds
    /// unless the response carries a new one. An ID-token agent whose sign-in holds no usable ID
    /// token afterwards gets nothing.
    nonisolated static func refreshedCredentials(
        from tokens: AppAuthOIDCTokenSet,
        refreshToken: String?,
        origin: String,
        issuer: String,
        previous: A2AAgentOIDCCredentials?,
        sending token: A2ASignInToken
    ) -> A2AAgentOIDCCredentials? {
        var credentials = A2AAgentOIDCCredentials(
            accessToken: tokens.accessToken,
            refreshToken: refreshToken,
            expirationDate: tokens.expirationDate,
            origin: origin,
            issuer: issuer
        )
        // A refresh rarely returns a new ID token, so the sign-in keeps naming who it is for.
        credentials.principal = A2AOIDCPrincipal.label(fromIDToken: tokens.idToken)
            ?? previous?.principal
            ?? A2AOIDCPrincipal.label(fromIDToken: previous?.idToken)
        guard let idToken = previous?.idToken,
              let expirationDate = previous?.idTokenExpirationDate else {
            return token == .idToken ? nil : credentials
        }
        if let refreshed = tokens.idToken, let expiresAt = OIDIDToken(idTokenString: refreshed)?.expiresAt {
            credentials.idToken = refreshed
            credentials.idTokenExpirationDate = expiresAt
        } else {
            credentials.idToken = idToken
            credentials.idTokenExpirationDate = expirationDate
        }
        return credentials
    }

    func refresh(_ context: A2AOIDCCredentialContext) async throws -> String {
        try ensureOperationActive()
        guard let identity = agent.credentialIdentity,
              case .openIDConnect = identity.scheme,
              agent.credentialKey != nil,
              let refreshToken = context.credentials.refreshToken,
              !refreshToken.isEmpty,
              let metadata = context.metadata else {
            throw A2AError.authenticationRequired
        }
        let credentials = context.credentials
        let snapshot = try makeAuthorizationSnapshot(
            credentials: credentials,
            metadata: metadata,
            credentialReadFailed: false,
            storageKey: context.storageKey,
            metadataKey: context.metadataKey
        )
        try validateRefreshSnapshot(snapshot)
        let key = RefreshKey(snapshot: snapshot)
        let candidate = Task { @MainActor in
            try await self.performRefresh(snapshot: snapshot, refreshToken: refreshToken, metadata: metadata)
        }
        let (reservation, _) = credentialStorage.reserveRefresh(
            key,
            task: candidate,
            snapshot: snapshot
        )
        switch reservation {
        case .existing(let task):
            candidate.cancel()
            return try await waitForRefresh(task, snapshot: snapshot)
        case .reserved(let id, let task):
            refreshTask = task
            refreshReservationID = id
            defer {
                credentialStorage.clearRefreshTask(id, for: key)
                if refreshReservationID == id {
                    refreshTask = nil
                    refreshReservationID = nil
                }
            }
            do {
                return try await waitForRefresh(task, snapshot: snapshot)
            } catch {
                if Task.isCancelled { task.cancel() }
                throw error
            }
        }
    }

    private func validateRefreshSnapshot(_ snapshot: A2AAuthorizationSnapshot) throws {
        try validateSnapshot(snapshot)
        guard let credentials = snapshot.credentials,
              let metadata = snapshot.metadata,
              metadataIsUsableForSnapshot(metadata, identity: snapshot.identity),
              credentialStorage.oidcCredentialsAreUsable(
                credentials,
                identity: snapshot.identity,
                metadata: metadata
              ) else {
            throw A2AError.authenticationRequired
        }
    }

    private func performRefresh(
        snapshot: A2AAuthorizationSnapshot,
        refreshToken: String,
        metadata: A2AAgentOAuthMetadata
    ) async throws -> A2AStoredOIDCCredentials {
        do {
            try validateRefreshSnapshot(snapshot)
            guard let issuer = URL(string: metadata.issuer),
                  let authorizationEndpoint = URL(string: metadata.authorizationEndpoint),
                  let tokenEndpoint = URL(string: metadata.tokenEndpoint),
                  A2AOIDCDiscovery.isSecureTransport(issuer),
                  A2AOIDCDiscovery.isSecureTransport(authorizationEndpoint),
                  A2AOIDCDiscovery.isSecureTransport(tokenEndpoint) else {
                throw A2AError.authenticationRequired
            }
            let tokens = try await oidcManager.refresh(
                authorizationEndpoint: authorizationEndpoint,
                tokenEndpoint: tokenEndpoint,
                issuer: issuer,
                clientID: Self.clientID,
                refreshToken: refreshToken
            )
            // The token response is not a commit by itself. Recheck the complete old snapshot
            // before writing, then validate every field of the proposed updated credential.
            try validateSnapshot(snapshot)
            guard let updated = Self.refreshedCredentials(
                from: tokens,
                refreshToken: tokens.refreshToken ?? refreshToken,
                origin: snapshot.origin,
                issuer: metadata.issuer,
                previous: snapshot.credentials,
                sending: agent.signInToken
            ) else {
                throw A2AError.authenticationRequired
            }
            try validateUpdatedCredentials(updated, snapshot: snapshot, metadata: metadata)
            guard keychainManager.setA2AAgentOIDCCredentials(updated, agentID: snapshot.storageKey) else {
                // A failed write can still have changed the entry in a custom Keychain
                // implementation. Compensate only if the complete value is exactly ours.
                restoreCredentials(
                    snapshot.credentials,
                    expected: updated,
                    storageKey: snapshot.storageKey
                )
                throw A2AError.authenticationRequired
            }

            // Verify the complete credential value and the metadata entry, not merely the access
            // token returned by the token endpoint. If verification fails, compensate only when
            // the entry still contains the exact value written by this refresh.
            return try verifyRefreshedCredentials(
                updated: updated,
                snapshot: snapshot,
                metadata: metadata
            )
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated || generation != snapshot.generation {
                throw CancellationError()
            }
            try handleRejectedRefresh(error, snapshot: snapshot)
            throw error
        }
    }

    private func verifyRefreshedCredentials(
        updated: A2AAgentOIDCCredentials,
        snapshot: A2AAuthorizationSnapshot,
        metadata: A2AAgentOAuthMetadata
    ) throws -> A2AAgentOIDCCredentials {
        let verification = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
        let currentMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey)
        guard case .found(let current) = verification,
              current == updated,
              currentMetadata == metadata,
              metadataIsUsableForSnapshot(metadata, identity: snapshot.identity),
              credentialStorage.oidcCredentialsAreUsable(
                current,
                identity: snapshot.identity,
                metadata: metadata
              ) else {
            if case .found(let current) = verification, current == updated {
                restoreCredentials(
                    snapshot.credentials,
                    expected: updated,
                    storageKey: snapshot.storageKey
                )
            }
            if case .failed = verification { throw A2AError.authenticationRequired }
            throw CancellationError()
        }
        return current
    }

    private func handleRejectedRefresh(
        _ error: Error,
        snapshot: A2AAuthorizationSnapshot
    ) throws {
        guard Self.isRejectedRefreshError(error) else { return }
        do {
            try validateSnapshotBinding(snapshot)
        } catch {
            throw CancellationError()
        }
        guard settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey) == snapshot.metadata else {
            throw CancellationError()
        }
        switch keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey) {
        case .found(let current) where current == snapshot.credentials:
            keychainManager.deleteA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
            throw A2AError.authenticationRequired
        case .found, .notFound:
            throw CancellationError()
        case .failed:
            throw A2AError.authenticationRequired
        }
    }

    private func waitForRefresh(
        _ task: Task<A2AStoredOIDCCredentials, Error>,
        snapshot: A2AAuthorizationSnapshot
    ) async throws -> String {
        do {
            let updated = try await task.value
            try ensureOperationActive(generation: snapshot.generation)
            try validateSnapshotBinding(snapshot)
            guard settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey) == snapshot.metadata,
                  let metadata = snapshot.metadata else {
                throw CancellationError()
            }
            let read = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
            if case .failed = read { throw A2AError.authenticationRequired }
            guard case .found(let current) = read,
                  current == updated,
                  metadataIsUsableForSnapshot(metadata, identity: snapshot.identity),
                  credentialStorage.oidcCredentialsAreUsable(
                    current,
                    identity: snapshot.identity,
                    metadata: metadata
                  ),
                  credentialStorage.oidcCredentialsMatch(current, identity: snapshot.identity) else {
                throw CancellationError()
            }
            return current.accessToken
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated || generation != snapshot.generation {
                throw CancellationError()
            }
            throw error
        }
    }

    private func expiringOwnRecordLegacyIDTokenContext(
        identity: A2ACredentialIdentity,
        credentialKey: String
    ) -> A2AOIDCCredentialContext? {
        guard agent.signInToken == .idToken,
              agent.id != credentialKey,
              case .notFound = keychainManager.readA2AAgentOIDCCredentials(agentID: credentialKey),
              case .notFound = settingsManager.readA2AAgentOAuthMetadata(agentID: credentialKey) else {
            return nil
        }
        let agents = settingsManager.getA2AAgents()
        guard agents.contains(where: {
                  $0.id == agent.id &&
                  $0.credentialIdentity == identity &&
                  $0.credentialKey == credentialKey
              }),
              currentIdentityMatches(identity, credentialKey: credentialKey, in: agents),
              credentialStorage.legacyIDsProvenance(
                  identity: identity,
                  credentialKey: credentialKey,
                  additionalAgents: agents,
                  provenanceOnly: true
              ).isEmpty else {
            return nil
        }
        guard case .found(let credentials) = keychainManager.readA2AAgentOIDCCredentials(agentID: agent.id) else {
            return nil
        }
        guard let metadata = settingsManager.getA2AAgentOAuthMetadata(agentID: agent.id),
              metadataIsUsableForSnapshot(metadata, identity: identity),
              credentialStorage.oidcCredentialsAreUsable(
                  credentials,
                  identity: identity,
                  metadata: metadata
              ),
              credentialStorage.oidcCredentialsMatch(credentials, identity: identity),
              let selected = Self.tokenAndExpiration(for: credentials, sending: .idToken),
              let expirationDate = selected.expirationDate,
              expirationDate.timeIntervalSinceNow <= Self.refreshSkew else {
            return nil
        }
        return A2AOIDCCredentialContext(
            credentials: credentials,
            storageKey: agent.id,
            metadata: metadata,
            metadataKey: agent.id
        )
    }

    func validAccessToken() async throws -> String {
        try ensureOperationActive()
        guard let identity = agent.credentialIdentity,
              case .openIDConnect = identity.scheme,
              let credentialKey = agent.credentialKey else {
            throw A2AError.authenticationRequired
        }
        // Read and validate the canonical snapshot before the storage layer has a chance to
        // migrate or clean up any entries. The raw-entry helper also rejects invalid metadata
        // at provenanced legacy locations before migration can promote it.
        let snapshot = try makeAuthorizationSnapshot()
        try validateSnapshot(snapshot)
        try validateStoredOIDCEntries(identity: identity, credentialKey: credentialKey)
        let legacyContext = expiringOwnRecordLegacyIDTokenContext(
            identity: identity,
            credentialKey: credentialKey
        )
        var credentials = legacyContext?.credentials
        if credentials == nil {
            credentials = credentialStorage.oidcCredentials(
                identity: identity,
                credentialKey: credentialKey
            )
        }
        guard let credentials,
              let selected = Self.tokenAndExpiration(for: credentials, sending: agent.signInToken) else {
            throw A2AError.authenticationRequired
        }
        if let expirationDate = selected.expirationDate,
           expirationDate.timeIntervalSinceNow <= Self.refreshSkew {
            if agent.signInToken == .idToken, let legacyContext {
                return try await refreshIDToken(legacyContext)
            }
            guard let context = credentialStorage.oidcCredentialContext(
                identity: identity,
                credentialKey: credentialKey
            ) else {
                throw A2AError.authenticationRequired
            }
            if agent.signInToken == .idToken {
                return try await refreshIDToken(context)
            }
            return try await refresh(context)
        }
        try ensureOperationActive()
        return selected.token
    }
}

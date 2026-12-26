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
        // The complete snapshot, rather than just credentialKey/generation/credentials, is the
        // reservation key. Two different storage or metadata contexts therefore cannot join.
        let key = RefreshKey(snapshot: snapshot)
        let candidate = Task { @MainActor in
            try await self.performRefresh(snapshot: snapshot, refreshToken: refreshToken, metadata: metadata)
        }
        let (reservation, reservationSnapshot) = credentialStorage.reserveRefresh(
            key,
            task: candidate,
            snapshot: snapshot
        )
        switch reservation {
        case .existing(let task):
            candidate.cancel()
            return try await waitForRefresh(task, snapshot: reservationSnapshot)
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
            let updated = A2AAgentOIDCCredentials(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken ?? refreshToken,
                expirationDate: tokens.expirationDate,
                origin: snapshot.origin,
                issuer: metadata.issuer
            )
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
}

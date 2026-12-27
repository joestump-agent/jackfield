//
//  A2AAgentOIDCAuthManager.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import Foundation

nonisolated struct A2AAuthorizationSnapshot: Equatable, Sendable {
    let generation: UUID
    let credentialKey: String
    let identity: A2ACredentialIdentity
    let scopes: [String]
    let discoveryURL: String
    let origin: String
    let credentials: A2AAgentOIDCCredentials?
    let metadata: A2AAgentOAuthMetadata?
    let credentialReadFailed: Bool
    let storageKey: String
    let metadataKey: String

    init(
        generation: UUID,
        credentialKey: String,
        identity: A2ACredentialIdentity,
        scopes: [String],
        discoveryURL: String,
        origin: String,
        credentials: A2AAgentOIDCCredentials? = nil,
        metadata: A2AAgentOAuthMetadata? = nil,
        credentialReadFailed: Bool = false,
        storageKey: String? = nil,
        metadataKey: String? = nil
    ) {
        self.generation = generation
        self.credentialKey = credentialKey
        self.identity = identity
        self.scopes = scopes
        self.discoveryURL = discoveryURL
        self.origin = origin
        self.credentials = credentials
        self.metadata = metadata
        self.credentialReadFailed = credentialReadFailed
        self.storageKey = storageKey ?? credentialKey
        self.metadataKey = metadataKey ?? credentialKey
    }

    /// Whether two snapshots refresh the same stored sign-in. Every record that shares a
    /// credential identity reads one Keychain entry, so their managers must send one refresh
    /// request for it; a manager's own generation and the token it sends do not matter.
    func sharesRefreshContext(with other: A2AAuthorizationSnapshot) -> Bool {
        credentialKey == other.credentialKey &&
            identity == other.identity &&
            scopes == other.scopes &&
            discoveryURL == other.discoveryURL &&
            origin == other.origin &&
            credentials == other.credentials &&
            metadata == other.metadata &&
            credentialReadFailed == other.credentialReadFailed &&
            storageKey == other.storageKey &&
            metadataKey == other.metadataKey
    }
}

nonisolated struct A2AOIDCCredentialContext: Sendable {
    let credentials: A2AAgentOIDCCredentials
    let storageKey: String
    let metadata: A2AAgentOAuthMetadata?
    let metadataKey: String
}

nonisolated struct RefreshKey: Hashable, Sendable {
    /// Every record that shares a credential identity reads one Keychain entry, so their managers
    /// share one in-flight refresh for it.
    let snapshot: A2AAuthorizationSnapshot

    init(snapshot: A2AAuthorizationSnapshot) {
        self.snapshot = snapshot
    }

    var credentialKey: String { snapshot.credentialKey }
    var generation: UUID { snapshot.generation }
    var credentials: A2AAgentOIDCCredentials? { snapshot.credentials }

    static func == (lhs: RefreshKey, rhs: RefreshKey) -> Bool {
        lhs.snapshot.sharesRefreshContext(with: rhs.snapshot)
    }

    func hash(into hasher: inout Hasher) {
        // Metadata is Equatable but not Hashable, so it takes part in equality only.
        snapshot.credentialKey.hash(into: &hasher)
        snapshot.identity.hash(into: &hasher)
        snapshot.storageKey.hash(into: &hasher)
        snapshot.metadataKey.hash(into: &hasher)
        snapshot.credentials.hash(into: &hasher)
    }
}

enum RefreshReservation {
    case existing(Task<A2AStoredOIDCCredentials, Error>)
    case reserved(id: UUID, task: Task<A2AStoredOIDCCredentials, Error>)
}

@MainActor
final class A2AAgentOIDCAuthManager {
    nonisolated static let redirectURL = URL(string: "jackfield://a2a-oauth-callback") ?? URL(fileURLWithPath: "/")
    nonisolated static let clientID = "jackfield"
    nonisolated static let defaultScopes = ["openid", "profile", "email", "offline_access"]
    nonisolated static let groupsScope = "groups"
    nonisolated static let refreshSkew: TimeInterval = 60

    let agent: A2AAgentRecord
    let settingsManager: SettingsManagerProtocol
    let keychainManager: KeychainManagerProtocol
    let credentialStorage: A2ACredentialStorage
    let oidcManager: AppAuthOIDCManager
    let discovery: any A2AOIDCDiscovering
    var refreshTask: Task<A2AStoredOIDCCredentials, Error>?
    var refreshReservationID: UUID?
    var invalidated = false

    private(set) var generation = UUID()
    var credentialKey: String? { agent.credentialKey }
    var flowCredentialKey: String { agent.credentialKey ?? agent.id }

    var authorizationSnapshot: A2AAuthorizationSnapshot? {
        guard !invalidated else { return nil }
        return try? makeAuthorizationSnapshot()
    }

    init(
        agent: A2AAgentRecord,
        settingsManager: SettingsManagerProtocol,
        keychainManager: KeychainManagerProtocol,
        credentialStorage: A2ACredentialStorage? = nil,
        discovery: any A2AOIDCDiscovering = A2AOIDCDiscovery(),
        presentationProvider: any AppAuthOIDCPresentationProviding = DefaultAppAuthOIDCPresentationProvider()
    ) {
        self.agent = agent
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.credentialStorage = credentialStorage ?? A2ACredentialStorage(
            settingsManager: settingsManager,
            keychainManager: keychainManager
        )
        self.discovery = discovery
        oidcManager = AppAuthOIDCManager(
            redirectURL: Self.redirectURL,
            errorMapper: A2AAgentAppAuthErrorMapper(),
            presentationProvider: presentationProvider
        )
    }

    func requestedScopes(supported: [String] = []) -> [String] {
        var scopes = A2AOIDCScopes.effective(agent.scopes)
        if agent.signInToken == .idToken,
           supported.contains(Self.groupsScope),
           !scopes.contains(Self.groupsScope) {
            scopes.append(Self.groupsScope)
        }
        return scopes
    }

    /// Builds the credentials to persist for a token response. An ID-token sign-in is incomplete
    /// without both the ID token and the expiry encoded in it; an access-token sign-in does not
    /// retain an ID token merely because the provider returned one.
    private nonisolated static func credentials(
        from tokens: AppAuthOIDCTokenSet,
        refreshToken: String?,
        origin: String,
        issuer: String,
        sending token: A2ASignInToken
    ) -> A2AAgentOIDCCredentials? {
        var credentials = A2AAgentOIDCCredentials(
            accessToken: tokens.accessToken,
            refreshToken: refreshToken,
            expirationDate: tokens.expirationDate,
            origin: origin,
            issuer: issuer
        )
        credentials.principal = A2AOIDCPrincipal.label(fromIDToken: tokens.idToken)
        guard token == .idToken else { return credentials }
        guard let idToken = tokens.idToken, let expiresAt = OIDIDToken(idTokenString: idToken)?.expiresAt else {
            return nil
        }
        credentials.idToken = idToken
        credentials.idTokenExpirationDate = expiresAt
        return credentials
    }

    func authorizationSnapshotEquals(_ other: A2AAuthorizationSnapshot?) -> Bool {
        guard let snapshot = authorizationSnapshot else { return false }
        return snapshot == other
    }

    func isSameAuthorization(as other: A2AAgentOIDCAuthManager) -> Bool {
        guard let snapshot = authorizationSnapshot,
              let otherSnapshot = other.authorizationSnapshot else { return false }
        return snapshot == otherSnapshot
    }

    func handleCallbackURL(_ url: URL) -> Bool {
        guard !invalidated else { return false }
        return oidcManager.handleCallbackURL(url)
    }

    func ownsAgentID(_ id: String) -> Bool {
        id == agent.id || id == agent.derivedID || agent.legacyIDs.contains(id)
    }

    func ownsCredentialKey(_ key: String) -> Bool {
        credentialKey == key
    }

    func cancelRefresh() {
        refreshTask?.cancel()
    }

    func cancel() {
        guard !invalidated else { return }
        invalidated = true
        let oldGeneration = generation
        refreshTask?.cancel()
        oidcManager.cancelPendingFlows(credentialKey: flowCredentialKey, generation: oldGeneration)
        generation = UUID()
    }

}

@MainActor extension A2AAgentOIDCAuthManager {
    static func tokenAndExpiration(
        for credentials: A2AAgentOIDCCredentials,
        sending token: A2ASignInToken
    ) -> (token: String, expirationDate: Date?)? {
        switch token {
        case .accessToken:
            guard !credentials.accessToken.isEmpty else { return nil }
            return (credentials.accessToken, credentials.expirationDate)
        case .idToken:
            guard let idToken = credentials.idToken,
                  !idToken.isEmpty,
                  let expirationDate = credentials.idTokenExpirationDate else { return nil }
            return (idToken, expirationDate)
        }
    }

    func validateUpdatedCredentialsForTokenChoice(
        _ credentials: A2AAgentOIDCCredentials,
        snapshot: A2AAuthorizationSnapshot,
        metadata: A2AAgentOAuthMetadata,
        sending token: A2ASignInToken
    ) throws {
        try validateUpdatedCredentials(credentials, snapshot: snapshot, metadata: metadata)
        guard Self.tokenAndExpiration(for: credentials, sending: token) != nil else {
            throw A2AError.authenticationRequired
        }
    }

    /// The ID-token equivalent of the checked authorization commit in the authorization extension.
    /// It constructs and validates the complete credential before the first metadata write, then
    /// uses the same read-back and rollback protections as an access-token commit.
    func commitAuthorizationWithIDToken(
        snapshot: A2AAuthorizationSnapshot,
        configuration: A2AOIDCConfiguration,
        tokens: AppAuthOIDCTokenSet,
        metadata: A2AAgentOAuthMetadata
    ) throws {
        guard let newCredentials = Self.credentials(
            from: tokens,
            refreshToken: tokens.refreshToken,
            origin: snapshot.origin,
            issuer: configuration.issuer.absoluteString,
            sending: .idToken
        ) else {
            throw A2AError.invalidResponse
        }
        try validateSnapshot(snapshot)
        try validateConfiguration(configuration, snapshot: snapshot, metadata: metadata)
        try validateUpdatedCredentialsForTokenChoice(
            newCredentials,
            snapshot: snapshot,
            metadata: metadata,
            sending: .idToken
        )

        let previousMetadata = settingsManager.getA2AAgentOAuthMetadata(agentID: snapshot.metadataKey)
        guard previousMetadata == snapshot.metadata else { throw CancellationError() }
        let previousRead = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
        if case .failed = previousRead { throw A2AError.authenticationRequired }
        guard oidcReadMatches(previousRead, snapshot.credentials) else { throw CancellationError() }
        let previousCredentials: A2AStoredOIDCCredentials?
        if case .found(let value) = previousRead {
            previousCredentials = value
        } else {
            previousCredentials = nil
        }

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
            let currentRead = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
            if oidcReadMatches(currentRead, snapshot.credentials) {
                rollbackAuthorization(
                    snapshot: snapshot,
                    previousCredentials: previousCredentials,
                    previousMetadata: previousMetadata,
                    expectedCredentials: newCredentials,
                    expectedMetadata: metadata
                )
            }
            throw error
        }

        guard keychainManager.setA2AAgentOIDCCredentials(newCredentials, agentID: snapshot.storageKey) else {
            let current = keychainManager.readA2AAgentOIDCCredentials(agentID: snapshot.storageKey)
            if case .failed = current { throw A2AError.authenticationRequired }
            if !oidcReadMatches(current, snapshot.credentials) { throw CancellationError() }
            rollbackAuthorization(
                snapshot: snapshot,
                previousCredentials: previousCredentials,
                previousMetadata: previousMetadata,
                expectedCredentials: newCredentials,
                expectedMetadata: metadata
            )
            throw A2AError.authenticationRequired
        }

        try verifyIDTokenAuthorization(
            snapshot: snapshot,
            newCredentials: newCredentials,
            metadata: metadata,
            previousCredentials: previousCredentials,
            previousMetadata: previousMetadata
        )
    }

    private func verifyIDTokenAuthorization(
        snapshot: A2AAuthorizationSnapshot,
        newCredentials: A2AAgentOIDCCredentials,
        metadata: A2AAgentOAuthMetadata,
        previousCredentials: A2AAgentOIDCCredentials?,
        previousMetadata: A2AAgentOAuthMetadata?
    ) throws {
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
            try validateUpdatedCredentialsForTokenChoice(
                written,
                snapshot: snapshot,
                metadata: metadata,
                sending: .idToken
            )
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

    /// Refreshes an expiring ID token without using the access-token-only implementation in the
    /// refresh extension. Reservation, snapshot validation, read-back, rollback and rejected-
    /// refresh cleanup mirror that implementation; the reservation key includes the token choice.
    func refreshIDToken(_ context: A2AOIDCCredentialContext) async throws -> String {
        try ensureOperationActive()
        guard let identity = agent.credentialIdentity,
              case .openIDConnect = identity.scheme,
              agent.credentialKey != nil,
              let refreshToken = context.credentials.refreshToken,
              !refreshToken.isEmpty,
              let metadata = context.metadata,
              context.credentials.idToken != nil,
              context.credentials.idTokenExpirationDate != nil else {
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
        try validateIDTokenRefreshSnapshot(snapshot)
        let key = RefreshKey(snapshot: snapshot)
        let candidate = Task { @MainActor in
            try await self.performIDTokenRefresh(
                snapshot: snapshot,
                refreshToken: refreshToken,
                metadata: metadata
            )
        }
        let (reservation, _) = credentialStorage.reserveRefresh(
            key,
            task: candidate,
            snapshot: snapshot
        )
        switch reservation {
        case .existing(let task):
            candidate.cancel()
            return try await waitForIDTokenRefresh(task, snapshot: snapshot)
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
                return try await waitForIDTokenRefresh(task, snapshot: snapshot)
            } catch {
                if Task.isCancelled { task.cancel() }
                throw error
            }
        }
    }

    private func validateIDTokenRefreshSnapshot(_ snapshot: A2AAuthorizationSnapshot) throws {
        try validateSnapshot(snapshot, allowOwnRecordLegacyID: true)
        guard let credentials = snapshot.credentials,
              let metadata = snapshot.metadata,
              metadataIsUsableForSnapshot(metadata, identity: snapshot.identity),
              credentialStorage.oidcCredentialsAreUsable(
                credentials,
                identity: snapshot.identity,
                metadata: metadata
              ),
              credentials.idToken != nil,
              credentials.idTokenExpirationDate != nil else {
            throw A2AError.authenticationRequired
        }
    }

    private func performIDTokenRefresh(
        snapshot: A2AAuthorizationSnapshot,
        refreshToken: String,
        metadata: A2AAgentOAuthMetadata
    ) async throws -> A2AStoredOIDCCredentials {
        do {
            try validateIDTokenRefreshSnapshot(snapshot)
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
            try validateSnapshot(snapshot, allowOwnRecordLegacyID: true)
            guard let updated = Self.refreshedCredentials(
                from: tokens,
                refreshToken: tokens.refreshToken ?? refreshToken,
                origin: snapshot.origin,
                issuer: metadata.issuer,
                previous: snapshot.credentials,
                sending: .idToken
            ) else {
                // Remove only the exact snapshot that was being refreshed.
                try discardIDTokenRefreshCredentials(snapshot: snapshot)
                throw A2AError.authenticationRequired
            }
            try validateUpdatedCredentialsForTokenChoice(
                updated,
                snapshot: snapshot,
                metadata: metadata,
                sending: .idToken
            )
            let idTokenIsUsable = Self.tokenAndExpiration(for: updated, sending: .idToken)
                .map { ($0.expirationDate ?? .distantPast).timeIntervalSinceNow > Self.refreshSkew } ?? false
            if !idTokenIsUsable, snapshot.storageKey != snapshot.credentialKey {
                try discardIDTokenRefreshCredentials(snapshot: snapshot)
                throw A2AError.authenticationRequired
            }
            guard keychainManager.setA2AAgentOIDCCredentials(updated, agentID: snapshot.storageKey) else {
                restoreCredentials(
                    snapshot.credentials,
                    expected: updated,
                    storageKey: snapshot.storageKey
                )
                throw A2AError.authenticationRequired
            }
            return try verifyIDTokenRefreshedCredentials(
                updated: updated,
                snapshot: snapshot,
                metadata: metadata,
                requiresIDToken: idTokenIsUsable
            )
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated || generation != snapshot.generation {
                throw CancellationError()
            }
            try handleRejectedIDTokenRefresh(error, snapshot: snapshot)
            throw error
        }
    }

    private func verifyIDTokenRefreshedCredentials(
        updated: A2AAgentOIDCCredentials,
        snapshot: A2AAuthorizationSnapshot,
        metadata: A2AAgentOAuthMetadata,
        requiresIDToken: Bool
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
              ),
              !requiresIDToken || Self.tokenAndExpiration(for: current, sending: .idToken)
                .map { ($0.expirationDate ?? .distantPast).timeIntervalSinceNow > Self.refreshSkew } == true else {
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

    private func discardIDTokenRefreshCredentials(snapshot: A2AAuthorizationSnapshot) throws {
        do {
            try validateSnapshotBinding(snapshot, allowOwnRecordLegacyID: true)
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

    private func handleRejectedIDTokenRefresh(
        _ error: Error,
        snapshot: A2AAuthorizationSnapshot
    ) throws {
        guard Self.isRejectedRefreshError(error) else { return }
        try discardIDTokenRefreshCredentials(snapshot: snapshot)
    }

    private func waitForIDTokenRefresh(
        _ task: Task<A2AStoredOIDCCredentials, Error>,
        snapshot: A2AAuthorizationSnapshot
    ) async throws -> String {
        do {
            let updated = try await task.value
            try ensureOperationActive(generation: snapshot.generation)
            try validateSnapshotBinding(snapshot, allowOwnRecordLegacyID: true)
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
            guard let selected = Self.tokenAndExpiration(for: current, sending: .idToken),
                  let expirationDate = selected.expirationDate,
                  expirationDate.timeIntervalSinceNow > Self.refreshSkew else {
                throw A2AError.authenticationRequired
            }
            return selected.token
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated || generation != snapshot.generation {
                throw CancellationError()
            }
            throw error
        }
    }
}

private struct A2AAgentAppAuthErrorMapper: AppAuthOIDCErrorMapper {
    @MainActor
    func authorizationError(from error: Error?) -> Error {
        guard let error else { return A2AError.authenticationRequired }
        return error
    }

    @MainActor
    func refreshError(from error: Error?) -> Error {
        guard let error else { return A2AError.authenticationRequired }
        return error
    }
}

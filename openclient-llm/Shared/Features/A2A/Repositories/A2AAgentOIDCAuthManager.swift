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
}

nonisolated struct A2AOIDCCredentialContext: Sendable {
    let credentials: A2AAgentOIDCCredentials
    let storageKey: String
    let metadata: A2AAgentOAuthMetadata?
    let metadataKey: String
}

nonisolated struct RefreshKey: Hashable, Sendable {
    /// The complete authorization snapshot is the reservation identity. In particular, the same
    /// credential key, generation, and credentials must not join refreshes using different
    /// storage or metadata entries.
    let snapshot: A2AAuthorizationSnapshot

    // These computed properties keep the existing storage registry's credential-key lookup
    // source-compatible. The lookup itself is not used by the refresh path below.
    var credentialKey: String { snapshot.credentialKey }
    var generation: UUID { snapshot.generation }
    var credentials: A2AAgentOIDCCredentials? { snapshot.credentials }

    static func == (lhs: RefreshKey, rhs: RefreshKey) -> Bool {
        lhs.snapshot == rhs.snapshot
    }

    func hash(into hasher: inout Hasher) {
        // Equality is intentionally the complete snapshot. A constant-ish hash is valid and
        // avoids trying to hash metadata, which is Equatable but not Hashable.
        snapshot.generation.hash(into: &hasher)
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
    nonisolated static let refreshSkew: TimeInterval = 60

    let agent: A2AAgentRecord
    let settingsManager: SettingsManagerProtocol
    let keychainManager: KeychainManagerProtocol
    let credentialStorage: A2ACredentialStorage
    let oidcManager: AppAuthOIDCManager
    private let discovery: any A2AOIDCDiscovering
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

    func requestedScopes() -> [String] {
        A2AOIDCScopes.effective(agent.scopes)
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

    func signIn() async throws {
        try ensureOperationActive()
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
            scopes: snapshot.scopes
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
            try commitAuthorization(snapshot: snapshot, configuration: configuration, tokens: tokens, metadata: metadata)
            try ensureOperationActive(generation: snapshot.generation)
        } catch {
            if error is CancellationError || Task.isCancelled || invalidated || generation != snapshot.generation {
                throw CancellationError()
            }
            throw error
        }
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
        guard let credentials = credentialStorage.oidcCredentials(
            identity: identity,
            credentialKey: credentialKey
        ) else {
            throw A2AError.authenticationRequired
        }
        if let expirationDate = credentials.expirationDate,
           expirationDate.timeIntervalSinceNow <= Self.refreshSkew {
            guard let context = credentialStorage.oidcCredentialContext(
                identity: identity,
                credentialKey: credentialKey
            ) else {
                throw A2AError.authenticationRequired
            }
            return try await refresh(context)
        }
        try ensureOperationActive()
        return credentials.accessToken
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

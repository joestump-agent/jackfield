//
//  KagentAuthManager.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import AppAuth
import Connect
import Foundation

// MARK: - KagentAuthManager

/// OpenID Connect sign-in to a kagent server: discovery, the authorization-code flow with PKCE,
/// token storage in the Keychain, refresh, and sign-out.
@Observable
@MainActor
final class KagentAuthManager: KagentAccessTokenProvider {
    typealias RefreshPerformer = @MainActor @Sendable (KagentRefreshRequest) async throws -> KagentTokenSet
    typealias Authorizer = @MainActor @Sendable (KagentAuthorizationRequest) async throws -> KagentTokenSet
    typealias Revoker = @Sendable (_ endpoint: URL, _ clientID: String, _ refreshToken: String) async -> Void
    typealias PrincipalFetcher = @Sendable (_ client: any ProtocolClientInterface) async throws -> KagentPrincipal

    // MARK: - Properties

    static let shared = KagentAuthManager()

    /// Distinct from the MCP callback so a response cannot complete the wrong flow.
    nonisolated static let redirectURL = URL(string: "jackfield://kagent-oauth-callback")
        ?? URL(fileURLWithPath: "/")
    nonisolated static let scopes = ["openid", "profile", "email", "offline_access"]
    /// A token this close to expiry is refreshed ahead of time.
    nonisolated static let refreshSkew: TimeInterval = 60

    /// The signed-in user, or `nil` when signed out.
    private(set) var principal: KagentPrincipal?

    private let settingsManager: SettingsManagerProtocol
    private let keychainManager: KeychainManagerProtocol
    private let discovery: any KagentOIDCDiscovering
    private let registration: any KagentClientRegistration
    private let performRefresh: RefreshPerformer
    private let authorize: Authorizer
    private let performRevoke: Revoker
    private let fetchPrincipal: PrincipalFetcher
    private let now: @Sendable () -> Date
    private let oidcManager: AppAuthOIDCManager
    private var refreshTask: Task<String, Error>?
    private var resetObserver: NSObjectProtocol?
    /// Counts Reset App Data, so a sign-in under way can tell that the session it is building
    /// was discarded while it waited.
    private var appDataResetCount = 0

    var isSignedIn: Bool {
        principal != nil
    }

    /// The sign-in as one value that is the same on every device signed into the same account on
    /// the same server: the server's address and the signed-in principal's subject. Agent chat
    /// bindings carry it, so that a device signed into another account or server leaves their chats
    /// alone. nil when signed out, while the principal is not resolved yet, or while the server
    /// address does not parse.
    var signInID: String? {
        guard let principalID = principal?.id, !principalID.isEmpty,
              let serverURL = try? KagentServerAddress.normalizedBaseURL(
                  from: settingsManager.getKagentServerConfiguration().serverURL
              )
        else { return nil }
        let address = KagentServerAddress.origin(of: serverURL) + serverURL.path(percentEncoded: true)
        return "\(address)|\(principalID)"
    }

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        keychainManager: KeychainManagerProtocol = KeychainManager(),
        discovery: any KagentOIDCDiscovering = KagentOIDCDiscovery(),
        registration: (any KagentClientRegistration)? = nil,
        performRefresh: @escaping RefreshPerformer = KagentAuthManager.defaultRefresh,
        authorize: @escaping Authorizer = KagentAuthManager.defaultAuthorize,
        performRevoke: @escaping Revoker = KagentAuthManager.defaultRevoke,
        fetchPrincipal: @escaping PrincipalFetcher = KagentPrincipalResolver.resolve,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.discovery = discovery
        self.registration = registration ?? KagentStaticClientRegistration(settingsManager: settingsManager)
        oidcManager = AppAuthOIDCManager(
            redirectURL: Self.redirectURL,
            errorMapper: KagentAppAuthErrorMapper(),
            presentationProvider: DefaultAppAuthOIDCPresentationProvider()
        )
        self.performRefresh = performRefresh
        self.authorize = authorize
        self.performRevoke = performRevoke
        self.fetchPrincipal = fetchPrincipal
        self.now = now
        observeAppDataReset()
        restoreSession()
    }

    isolated deinit {
        if let resetObserver { NotificationCenter.default.removeObserver(resetObserver) }
    }

    // MARK: - Public

    /// Runs sign-in, stores the session, and resolves the signed-in principal with `GetCurrentUser`.
    func signIn() async throws {
        let serverURL = try KagentServerAddress.normalizedBaseURL(
            from: settingsManager.getKagentServerConfiguration().serverURL
        )
        let issuer = try KagentServerAddress.issuerURL(
            for: settingsManager.getKagentServerConfiguration(), serverURL: serverURL
        )
        let resetCount = appDataResetCount
        let configuration = try await discovery.discoverConfiguration(issuer: issuer)
        try ensureAppDataNotReset(since: resetCount)
        settingsManager.setKagentOAuthMetadata(KagentOAuthMetadata(
            issuer: configuration.issuer.absoluteString,
            authorizationEndpoint: configuration.authorizationEndpoint.absoluteString,
            tokenEndpoint: configuration.tokenEndpoint.absoluteString,
            revocationEndpoint: configuration.revocationEndpoint?.absoluteString
        ))
        let clientID = try await registration.clientID(for: issuer)
        try ensureAppDataNotReset(since: resetCount)
        let tokens = try await authorize(KagentAuthorizationRequest(
            configuration: configuration,
            clientID: clientID,
            redirectURL: Self.redirectURL,
            scopes: Self.scopes
        ))
        try ensureAppDataNotReset(since: resetCount)
        store(KagentCredentials(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            accessTokenExpirationDate: tokens.expirationDate,
            origin: KagentServerAddress.origin(of: serverURL),
            principalID: nil,
            principalLabel: nil
        ))
        // The session exists from here on, even if the principal cannot be resolved yet.
        principal = KagentPrincipal(id: nil, label: "")
        do {
            try await resolvePrincipal(serverURL: serverURL, accessToken: tokens.accessToken)
        } catch let error as KagentAuthError where error == .signInRequired || error == .serverUnreachable {
            // The server refuses the token it was just issued for, or nothing answered at the
            // address the token is bound to. Neither is a session the user can be told they have.
            await signOut()
            throw error
        } catch {
            try endSignInIfAppDataReset(since: resetCount, accessToken: tokens.accessToken)
            throw error
        }
        try endSignInIfAppDataReset(since: resetCount, accessToken: tokens.accessToken)
    }

    /// Revokes the grant at the provider when possible, then removes every trace of the session.
    func signOut() async {
        let credentials = keychainManager.getKagentCredentials()
        let metadata = settingsManager.getKagentOAuthMetadata()
        discardLocalSession()
        keychainManager.deleteKagentCredentials()
        settingsManager.setKagentOAuthMetadata(nil)
        guard let refreshToken = credentials?.refreshToken, !refreshToken.isEmpty,
              let metadata,
              let endpoint = metadata.revocationEndpoint.flatMap(URL.init(string:)),
              let issuer = URL(string: metadata.issuer),
              let clientID = try? await registration.clientID(for: issuer) else { return }
        await performRevoke(endpoint, clientID, refreshToken)
    }

    /// Signs the user out when the kagent server now points at a different origin: the stored
    /// tokens were issued for the previous one and must not be sent to the new server.
    func serverConfigurationDidChange() async {
        guard let credentials = keychainManager.getKagentCredentials() else { return }
        let origin = (try? KagentServerAddress.normalizedBaseURL(
            from: settingsManager.getKagentServerConfiguration().serverURL
        )).map(KagentServerAddress.origin(of:))
        if origin != credentials.origin { await signOut() }
    }

    func validAccessToken(for origin: String) async throws -> String {
        try await validAccessToken(replacing: nil, for: origin)
    }

    func accessToken(replacing rejectedAccessToken: String, for origin: String) async throws -> String {
        try await validAccessToken(replacing: rejectedAccessToken, for: origin)
    }

    private func validAccessToken(replacing rejectedAccessToken: String?, for origin: String) async throws -> String {
        guard let credentials = keychainManager.getKagentCredentials(), !credentials.accessToken.isEmpty else {
            throw KagentAuthError.signInRequired
        }
        try ensureOrigin(for: credentials)
        // The session is intact, but this caller is not its server: a client built before the
        // configured server changed still sends to the previous one. It gets no token, and the
        // session is left alone.
        guard origin == credentials.origin else { throw KagentAuthError.signInRequired }
        if !isExpired(credentials), credentials.accessToken != rejectedAccessToken {
            return credentials.accessToken
        }
        if let refreshTask { return try await refreshTask.value }
        // Unstructured so cancelling one caller cannot abandon a rotation before its tokens are stored.
        let refreshTask = Task {
            defer { self.refreshTask = nil }
            return try await self.refresh(credentials)
        }
        self.refreshTask = refreshTask
        return try await refreshTask.value
    }

    /// Completes a pending sign-in when its callback URL arrives through the app's URL scheme.
    /// A callback AppAuth refuses ends its flow as a failed sign-in instead of leaving it pending:
    /// the provider redirects to the redirect URI once, so no later callback can complete it.
    func handleCallbackURL(_ url: URL) {
        _ = oidcManager.handleCallbackURL(url)
    }

    /// Ends a sign-in abandoned in the browser: fails every pending AppAuth flow with a user
    /// cancellation so its continuation resolves, and the sign-in ends as cancelled. This is the
    /// way out on macOS when the browser window is closed without the session reporting a
    /// dismissal, which would otherwise leave the sign-in pending with no way to end it.
    func cancelPendingSignIn() {
        oidcManager.cancelPendingFlows(failingWith: .userCanceledAuthorizationFlow)
    }

    var pendingAuthorizationFlows: LockedBox<[String: AppAuthOIDCManager.PendingFlow]> {
        oidcManager.pendingFlows
    }

    // MARK: - Private

    /// Reset App Data removes the Keychain record outside this manager; drop what it mirrors.
    private func observeAppDataReset() {
        resetObserver = NotificationCenter.default.addObserver(
            forName: .appDataDidReset,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleAppDataReset() }
        }
    }

    /// Reset App Data ends a sign-in under way: its session would be one the user has just erased.
    private func handleAppDataReset() {
        appDataResetCount += 1
        discardLocalSession()
    }

    private func ensureAppDataNotReset(since resetCount: Int) throws {
        guard resetCount == appDataResetCount else { throw KagentAuthError.signInCancelled }
    }

    /// Ends a sign-in whose tokens were already stored when Reset App Data discarded the session
    /// they belong to. A sign-in completed since the reset owns the session and is left alone.
    private func endSignInIfAppDataReset(since resetCount: Int, accessToken: String) throws {
        guard resetCount != appDataResetCount else { return }
        if let stored = keychainManager.getKagentCredentials(), stored.accessToken != accessToken {
            throw KagentAuthError.signInCancelled
        }
        principal = nil
        keychainManager.deleteKagentCredentials()
        throw KagentAuthError.signInCancelled
    }

    /// Restores a stored session after a cold start. Tokens bound to another origin are discarded.
    private func restoreSession() {
        guard let credentials = keychainManager.getKagentCredentials(),
              (try? ensureOrigin(for: credentials)) != nil else { return }
        principal = KagentPrincipal(id: credentials.principalID, label: credentials.principalLabel ?? "")
    }

    private func refresh(_ credentials: KagentCredentials) async throws -> String {
        guard let refreshToken = credentials.refreshToken, !refreshToken.isEmpty else {
            discardLocalSession()
            keychainManager.deleteKagentCredentials()
            throw KagentAuthError.signInRequired
        }
        let configuration = try await storedConfiguration()
        let clientID = try await registration.clientID(for: configuration.issuer)
        let tokens: KagentTokenSet
        do {
            tokens = try await performRefresh(KagentRefreshRequest(
                configuration: configuration,
                clientID: clientID,
                refreshToken: refreshToken
            ))
        } catch KagentAuthError.signInRequired {
            discardLocalSession()
            keychainManager.deleteKagentCredentials()
            throw KagentAuthError.signInRequired
        }
        // The user may have signed out while the exchange was in flight.
        guard keychainManager.getKagentCredentials()?.refreshToken == refreshToken else {
            throw KagentAuthError.signInRequired
        }
        var refreshed = credentials
        refreshed.accessToken = tokens.accessToken
        // RFC 6749 section 6: a response without a refresh token keeps the current one valid.
        refreshed.refreshToken = tokens.refreshToken ?? refreshToken
        refreshed.accessTokenExpirationDate = tokens.expirationDate
        store(refreshed)
        return refreshed.accessToken
    }

    private func storedConfiguration() async throws -> KagentOIDCConfiguration {
        if let metadata = settingsManager.getKagentOAuthMetadata(),
           let issuer = URL(string: metadata.issuer),
           let authorizationEndpoint = URL(string: metadata.authorizationEndpoint),
           let tokenEndpoint = URL(string: metadata.tokenEndpoint) {
            return KagentOIDCConfiguration(
                issuer: issuer,
                authorizationEndpoint: authorizationEndpoint,
                tokenEndpoint: tokenEndpoint,
                revocationEndpoint: metadata.revocationEndpoint.flatMap(URL.init(string:))
            )
        }
        let serverURL = try KagentServerAddress.normalizedBaseURL(
            from: settingsManager.getKagentServerConfiguration().serverURL
        )
        return try await discovery.discoverConfiguration(
            issuer: KagentServerAddress.issuerURL(
                for: settingsManager.getKagentServerConfiguration(), serverURL: serverURL
            )
        )
    }

    /// The server's answer is written only to the session the sign-in stored itself: one that
    /// Reset App Data, a sign-out, or a later sign-in has replaced in the meantime is left alone.
    private func resolvePrincipal(serverURL: URL, accessToken: String) async throws {
        let client = KagentConnectClientFactory.makeClient(baseURL: serverURL, tokenProvider: self)
        let principal = try await fetchPrincipal(client)
        if let stored = keychainManager.getKagentCredentials(), stored.accessToken != accessToken { return }
        if var credentials = keychainManager.getKagentCredentials() {
            credentials.principalID = principal.id
            credentials.principalLabel = principal.label
            store(credentials)
        }
        self.principal = principal
    }

    private func isExpired(_ credentials: KagentCredentials) -> Bool {
        guard let expirationDate = credentials.accessTokenExpirationDate else { return false }
        return expirationDate.timeIntervalSince(now()) <= Self.refreshSkew
    }

    /// Tokens are only handed out for the origin they were issued for.
    private func ensureOrigin(for credentials: KagentCredentials) throws {
        guard let serverURL = try? KagentServerAddress.normalizedBaseURL(
            from: settingsManager.getKagentServerConfiguration().serverURL
        ), KagentServerAddress.origin(of: serverURL) == credentials.origin else {
            Task { await signOut() }
            throw KagentAuthError.signInRequired
        }
    }

    private func store(_ credentials: KagentCredentials) {
        _ = keychainManager.setKagentCredentials(credentials)
    }

    /// Drops in-memory state only; the Keychain and Settings are cleared by the caller. A sign-in
    /// waiting in the browser ends as cancelled, since the session it is building is being dropped.
    private func discardLocalSession() {
        oidcManager.cancelPendingFlows(failingWith: .programCanceledAuthorizationFlow)
        refreshTask?.cancel()
        refreshTask = nil
        principal = nil
    }
}

private extension KagentAuthManager {
    static func defaultAuthorize(_ request: KagentAuthorizationRequest) async throws -> KagentTokenSet {
        let tokens = try await KagentAuthManager.shared.oidcManager.authorize(AppAuthOIDCAuthorizationRequest(
            authorizationEndpoint: request.configuration.authorizationEndpoint,
            tokenEndpoint: request.configuration.tokenEndpoint,
            issuer: request.configuration.issuer,
            clientID: request.clientID,
            redirectURL: request.redirectURL,
            scopes: request.scopes
        ))
        return KagentTokenSet(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            expirationDate: tokens.expirationDate
        )
    }

    static func defaultRefresh(_ request: KagentRefreshRequest) async throws -> KagentTokenSet {
        let tokens = try await KagentAuthManager.shared.oidcManager.refresh(
            authorizationEndpoint: request.configuration.authorizationEndpoint,
            tokenEndpoint: request.configuration.tokenEndpoint,
            issuer: request.configuration.issuer,
            clientID: request.clientID,
            refreshToken: request.refreshToken
        )
        return KagentTokenSet(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            expirationDate: tokens.expirationDate
        )
    }

    static func defaultRevoke(_ endpoint: URL, _ clientID: String, _ refreshToken: String) async {
        await KagentAuthManager.shared.oidcManager.revoke(endpoint: endpoint, clientID: clientID, refreshToken: refreshToken)
    }
}

private struct KagentAppAuthErrorMapper: AppAuthOIDCErrorMapper {
    @MainActor
    func authorizationError(from error: Error?) -> Error {
        KagentAuthManager.signInError(from: error)
    }

    @MainActor
    func refreshError(from error: Error?) -> Error {
        KagentAuthManager.rejectedGrantError(from: error)
    }
}

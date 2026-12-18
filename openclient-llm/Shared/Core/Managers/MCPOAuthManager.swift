//
//  MCPOAuthManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import AppAuth
import Foundation

// MARK: - MCPOAuthError

nonisolated enum MCPOAuthError: LocalizedError, Sendable, Equatable {
    case invalidServerURL
    case discoveryFailed
    case registrationFailed
    case registrationUnsupported
    case tokenExchangeFailed
    case signInRequired
    case presentationUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            String(localized: "The MCP server URL is not valid.")
        case .discoveryFailed:
            String(localized: "The authorization server metadata could not be loaded.")
        case .registrationFailed:
            String(localized: "Dynamic client registration with the authorization server failed.")
        case .registrationUnsupported:
            String(localized: "The authorization server does not support automatic client registration.")
        case .tokenExchangeFailed:
            String(localized: "The authorization server could not exchange or refresh tokens.")
        case .signInRequired:
            String(localized: "Sign in to this MCP server from Settings > Tools > MCP Servers before using its tools.")
        case .presentationUnavailable:
            String(localized: "The sign-in window could not be presented. Try again.")
        }
    }
}

// MARK: - Token refresh models

nonisolated struct MCPOAuthRefreshRequest: Equatable, Sendable {
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let client: MCPServerOAuthClient
    let refreshToken: String
}

nonisolated struct MCPOAuthTokens: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let expirationDate: Date?
}

// MARK: - MCPOAuthManager

@MainActor
final class MCPOAuthManager {
    typealias RefreshPerformer = @MainActor @Sendable (MCPOAuthRefreshRequest) async throws -> MCPOAuthTokens

    // MARK: - Properties

    static let shared = MCPOAuthManager()

    private let settingsManager: SettingsManagerProtocol
    private let keychainManager: KeychainManagerProtocol
    private let discovery: MCPOAuthDiscovery
    private let performRefresh: RefreshPerformer
    private var pendingFlows: [String: PendingOAuthFlow] = [:]
    private var refreshTasks: [String: Task<MCPServerOAuthCredentials, Error>] = [:]

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        keychainManager: KeychainManagerProtocol = KeychainManager(),
        discovery: MCPOAuthDiscovery = MCPOAuthDiscovery(),
        performRefresh: @escaping RefreshPerformer = MCPOAuthManager.performAppAuthRefresh
    ) {
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.discovery = discovery
        self.performRefresh = performRefresh
    }

    // MARK: - Public

    func authenticate(server: MCPServerConfiguration) async throws -> MCPServerOAuthCredentials {
        let serverId = server.id.uuidString
        let (authorizationRequest, flowState) = try await prepareAuthorization(server: server)
        let callback = makeAuthorizationCallback(serverId: serverId, flowState: flowState)
        return try await withCheckedThrowingContinuation { continuation in
#if os(macOS)
            guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first else {
                continuation.resume(throwing: MCPOAuthError.presentationUnavailable)
                return
            }
            let session = OIDAuthState.authState(
                byPresenting: authorizationRequest,
                presenting: window,
                callback: callback
            )
#else
            guard let viewController = topViewController() else {
                continuation.resume(throwing: MCPOAuthError.presentationUnavailable)
                return
            }
            let session = OIDAuthState.authState(
                byPresenting: authorizationRequest,
                presenting: viewController,
                callback: callback
            )
#endif
            pendingFlows[flowState] = PendingOAuthFlow(
                session: session,
                continuation: continuation
            )
        }
    }

    /// Exchanges the stored refresh token for new credentials.
    ///
    /// Concurrent tool calls share one exchange because a rotated refresh token is valid only once; replaying it makes
    /// some authorization servers revoke the whole grant. `rejectedAccessToken` is the token the server refused, so a
    /// caller that lost the race receives the credentials that already replaced it.
    func refresh(
        server: MCPServerConfiguration,
        rejectedAccessToken: String
    ) async throws -> MCPServerOAuthCredentials {
        let serverId = server.id.uuidString
        if let refreshTask = refreshTasks[serverId] { return try await refreshTask.value }
        if let stored = keychainManager.getMCPServerOAuthCredentials(serverId: serverId),
           !stored.accessToken.isEmpty, stored.accessToken != rejectedAccessToken {
            return stored
        }
        // Unstructured so cancelling one caller cannot abandon a rotation before its tokens are stored.
        let refreshTask = Task {
            defer { refreshTasks[serverId] = nil }
            return try await exchangeRefreshToken(server: server)
        }
        refreshTasks[serverId] = refreshTask
        return try await refreshTask.value
    }

    func signOut(serverId: String) {
        keychainManager.deleteMCPServerOAuthCredentials(serverId: serverId)
        keychainManager.deleteMCPServerOAuthClient(serverId: serverId)
        settingsManager.setPersonalMCPServerOAuthMetadata(nil, serverId: serverId)
    }

    /// Completes a pending authorization flow when its callback URL arrives through the app's
    /// URL scheme instead of the authentication session.
    func handleCallbackURL(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let state = components.queryItems?.first(where: { $0.name == "state" })?.value,
              let flow = pendingFlows[state] else { return }
        try? flow.session.resumeExternalUserAgentFlow(url)
    }
}

// MARK: - Private

private extension MCPOAuthManager {
    struct PendingOAuthFlow {
        let session: any OIDExternalUserAgentSession
        let continuation: CheckedContinuation<MCPServerOAuthCredentials, Error>
    }

    func makeAuthorizationCallback(
        serverId: String,
        flowState: String
    ) -> OIDAuthStateAuthorizationCallback {
        { authState, error in
            Task { @MainActor [weak self] in
                guard let self, let flow = self.pendingFlows.removeValue(forKey: flowState) else { return }
                if let authState, let credentials = self.storeCredentials(from: authState, serverId: serverId) {
                    flow.continuation.resume(returning: credentials)
                } else {
                    let underlyingError: Error? = error
                    flow.continuation.resume(throwing: underlyingError ?? MCPOAuthError.tokenExchangeFailed)
                }
            }
        }
    }

    func exchangeRefreshToken(server: MCPServerConfiguration) async throws -> MCPServerOAuthCredentials {
        let serverId = server.id.uuidString
        guard let refreshToken = keychainManager.getMCPServerOAuthCredentials(serverId: serverId)?.refreshToken,
              !refreshToken.isEmpty,
              let client = keychainManager.getMCPServerOAuthClient(serverId: serverId) else {
            signOut(serverId: serverId)
            throw MCPOAuthError.signInRequired
        }
        var metadata = try await resolveRefreshMetadata(server: server)
        guard let authorizationEndpoint = URL(string: metadata.authorizationEndpoint),
              let tokenEndpoint = URL(string: metadata.tokenEndpoint) else {
            throw MCPOAuthError.discoveryFailed
        }
        let tokens: MCPOAuthTokens
        do {
            tokens = try await performRefresh(MCPOAuthRefreshRequest(
                authorizationEndpoint: authorizationEndpoint,
                tokenEndpoint: tokenEndpoint,
                client: client,
                refreshToken: refreshToken
            ))
        } catch MCPOAuthError.signInRequired {
            // Only an explicit rejection invalidates the grant; an offline device keeps its credentials.
            signOut(serverId: serverId)
            throw MCPOAuthError.signInRequired
        }
        // The user may have signed out while the exchange was in flight.
        guard keychainManager.getMCPServerOAuthCredentials(serverId: serverId)?.refreshToken == refreshToken else {
            throw MCPOAuthError.signInRequired
        }
        // RFC 6749 section 6: a response without a refresh token keeps the current one valid.
        let credentials = MCPServerOAuthCredentials(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken ?? refreshToken
        )
        keychainManager.setMCPServerOAuthCredentials(
            accessToken: credentials.accessToken,
            refreshToken: credentials.refreshToken,
            serverId: serverId
        )
        metadata.accessTokenExpirationDate = tokens.expirationDate
        settingsManager.setPersonalMCPServerOAuthMetadata(metadata, serverId: serverId)
        return credentials
    }

    func resolveRefreshMetadata(server: MCPServerConfiguration) async throws -> MCPServerOAuthMetadata {
        if let metadata = settingsManager.getPersonalMCPServerOAuthMetadata(serverId: server.id.uuidString) {
            return metadata
        }
        let endpoints = try await discovery.discoverEndpoints(serverURL: validatedServerURL(server.url))
        return MCPServerOAuthMetadata(
            authorizationEndpoint: endpoints.authorizationEndpoint.absoluteString,
            tokenEndpoint: endpoints.tokenEndpoint.absoluteString,
            issuer: endpoints.issuer?.absoluteString,
            accessTokenExpirationDate: nil
        )
    }

    static func performAppAuthRefresh(_ request: MCPOAuthRefreshRequest) async throws -> MCPOAuthTokens {
        let tokenRequest = OIDTokenRequest(
            configuration: OIDServiceConfiguration(
                authorizationEndpoint: request.authorizationEndpoint,
                tokenEndpoint: request.tokenEndpoint
            ),
            grantType: OIDGrantTypeRefreshToken,
            authorizationCode: nil,
            redirectURL: nil,
            clientID: request.client.clientID,
            clientSecret: request.client.clientSecret,
            scopes: nil,
            refreshToken: request.refreshToken,
            codeVerifier: nil,
            additionalParameters: nil
        )
        return try await withCheckedThrowingContinuation { continuation in
            OIDAuthorizationService.perform(tokenRequest) { response, error in
                if let response, let accessToken = response.accessToken {
                    continuation.resume(returning: MCPOAuthTokens(
                        accessToken: accessToken,
                        refreshToken: response.refreshToken,
                        expirationDate: response.accessTokenExpirationDate
                    ))
                } else {
                    continuation.resume(throwing: refreshError(from: error))
                }
            }
        }
    }

    nonisolated static func refreshError(from error: Error?) -> Error {
        guard let error else { return MCPOAuthError.tokenExchangeFailed }
        let rejections: [OIDErrorCodeOAuthToken] = [.invalidGrant, .invalidClient, .unauthorizedClient]
        let nsError = error as NSError
        guard nsError.domain == OIDOAuthTokenErrorDomain,
              rejections.contains(where: { $0.rawValue == nsError.code }) else { return error }
        return MCPOAuthError.signInRequired
    }

    func prepareAuthorization(
        server: MCPServerConfiguration
    ) async throws -> (request: OIDAuthorizationRequest, flowState: String) {
        let endpoints = try await discovery.discoverEndpoints(serverURL: validatedServerURL(server.url))
        let serviceConfiguration = OIDServiceConfiguration(
            authorizationEndpoint: endpoints.authorizationEndpoint,
            tokenEndpoint: endpoints.tokenEndpoint,
            issuer: endpoints.issuer,
            registrationEndpoint: endpoints.registrationEndpoint
        )
        let redirectURL = Self.oauthRedirectURL()
        let client = try await registerOAuthClient(
            registrationEndpoint: endpoints.registrationEndpoint,
            serviceConfiguration: serviceConfiguration,
            redirectURL: redirectURL,
            serverId: server.id.uuidString
        )
        let authorizationRequest = OIDAuthorizationRequest(
            configuration: serviceConfiguration,
            clientId: client.clientID,
            clientSecret: client.clientSecret,
            scopes: nil,
            redirectURL: redirectURL,
            responseType: OIDResponseTypeCode,
            additionalParameters: nil
        )
        return (authorizationRequest, authorizationRequest.state ?? UUID().uuidString)
    }

    func storeCredentials(
        from authState: OIDAuthState,
        serverId: String
    ) -> MCPServerOAuthCredentials? {
        guard let tokenResponse = authState.lastTokenResponse,
              let accessToken = tokenResponse.accessToken, !accessToken.isEmpty else { return nil }
        let credentials = MCPServerOAuthCredentials(
            accessToken: accessToken,
            refreshToken: tokenResponse.refreshToken
        )
        keychainManager.setMCPServerOAuthCredentials(
            accessToken: credentials.accessToken,
            refreshToken: credentials.refreshToken,
            serverId: serverId
        )
        let requestConfiguration = authState.lastAuthorizationResponse.request.configuration
        let metadata = MCPServerOAuthMetadata(
            authorizationEndpoint: requestConfiguration.authorizationEndpoint.absoluteString,
            tokenEndpoint: requestConfiguration.tokenEndpoint.absoluteString,
            issuer: requestConfiguration.issuer?.absoluteString
                ?? requestConfiguration.discoveryDocument?.issuer.absoluteString,
            accessTokenExpirationDate: tokenResponse.accessTokenExpirationDate
        )
        settingsManager.setPersonalMCPServerOAuthMetadata(metadata, serverId: serverId)
        return credentials
    }

    func validatedServerURL(_ value: String) throws -> URL {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host?.isEmpty == false else {
            throw MCPOAuthError.invalidServerURL
        }
        return url
    }

    /// Registers on every sign-in because a stored client may belong to a previous authorization server.
    func registerOAuthClient(
        registrationEndpoint: URL?,
        serviceConfiguration: OIDServiceConfiguration,
        redirectURL: URL,
        serverId: String
    ) async throws -> MCPServerOAuthClient {
        guard registrationEndpoint != nil else { throw MCPOAuthError.registrationUnsupported }
        let registrationRequest = OIDRegistrationRequest(
            configuration: serviceConfiguration,
            redirectURIs: [redirectURL],
            responseTypes: nil,
            grantTypes: [OIDGrantTypeAuthorizationCode, OIDGrantTypeRefreshToken],
            subjectType: nil,
            tokenEndpointAuthMethod: "none",
            additionalParameters: nil
        )
        let registeredClient = try await withCheckedThrowingContinuation { continuation in
            OIDAuthorizationService.perform(registrationRequest) { response, error in
                if let response {
                    let client = MCPServerOAuthClient(
                        clientID: response.clientID,
                        clientSecret: response.clientSecret
                    )
                    continuation.resume(returning: client)
                } else {
                    let underlyingError: Error? = error
                    continuation.resume(throwing: underlyingError ?? MCPOAuthError.registrationFailed)
                }
            }
        }
        guard !registeredClient.clientID.isEmpty else {
            throw MCPOAuthError.registrationFailed
        }
        keychainManager.setMCPServerOAuthClient(
            clientID: registeredClient.clientID,
            clientSecret: registeredClient.clientSecret,
            serverId: serverId
        )
        return registeredClient
    }
}

// MARK: - Redirect

extension MCPOAuthManager {
    /// RFC 8252 private-use redirect in reverse-domain form. Authorization servers such as Cairn accept only this
    /// form of custom scheme, so it must not change back to the single-label `jackfield:` scheme.
    static func oauthRedirectURL() -> URL {
        guard let url = URL(string: "\(URLSchemeParser.oauthRedirectScheme):/oauth-callback") else {
            return URL(fileURLWithPath: "/")
        }
        return url
    }
}

#if !os(macOS)
private func topViewController() -> UIViewController? {
    let sceneWindows: [UIWindow] = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
    guard let keyWindow = sceneWindows.first(where: { $0.isKeyWindow }) ?? sceneWindows.first,
          var top = keyWindow.rootViewController else { return nil }
    while let presented = top.presentedViewController { top = presented }
    return top
}
#endif

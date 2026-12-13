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
        case .tokenExchangeFailed:
            String(localized: "The authorization server could not exchange or refresh tokens.")
        case .signInRequired:
            String(localized: "Sign in to this MCP server from Settings before using its tools.")
        case .presentationUnavailable:
            String(localized: "The sign-in window could not be presented. Try again.")
        }
    }
}

// MARK: - DiscoveredOAuthEndpoints

nonisolated struct DiscoveredOAuthEndpoints: Sendable {
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let registrationEndpoint: URL?
    let issuer: URL?
}

// MARK: - MCPOAuthManager

@MainActor
final class MCPOAuthManager {
    // MARK: - Properties

    static let shared = MCPOAuthManager()

    private let settingsManager: SettingsManagerProtocol
    private let keychainManager: KeychainManagerProtocol
    private var pendingFlows: [String: PendingOAuthFlow] = [:]

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        keychainManager: KeychainManagerProtocol = KeychainManager()
    ) {
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
    }

    // MARK: - Public

    func authenticate(
        server: MCPServerConfiguration,
        resourceMetadataURL: URL? = nil
    ) async throws -> MCPServerOAuthCredentials {
        let serverId = server.id.uuidString
        let (authorizationRequest, flowState) = try await prepareAuthorization(
            server: server, resourceMetadataURL: resourceMetadataURL, serverId: serverId
        )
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
                serverId: serverId,
                session: session,
                continuation: continuation
            )
        }
    }

    func refresh(server: MCPServerConfiguration) async throws -> MCPServerOAuthCredentials {
        let serverId = server.id.uuidString
        guard let existing = keychainManager.getMCPServerOAuthCredentials(serverId: serverId),
              let refreshToken = existing.refreshToken, !refreshToken.isEmpty,
              let client = keychainManager.getMCPServerOAuthClient(serverId: serverId) else {
            throw MCPOAuthError.signInRequired
        }
        let metadata = settingsManager.getPersonalMCPServerOAuthMetadata(serverId: serverId)
        let serviceConfiguration = try await resolveRefreshServiceConfiguration(
            server: server, metadata: metadata
        )
        let tokenRequest = OIDTokenRequest(
            configuration: serviceConfiguration,
            grantType: OIDGrantTypeRefreshToken,
            authorizationCode: nil,
            redirectURL: Self.oauthRedirectURL(),
            clientID: client.clientID,
            clientSecret: client.clientSecret,
            scopes: nil,
            refreshToken: refreshToken,
            codeVerifier: nil,
            additionalParameters: nil
        )
        return try await withCheckedThrowingContinuation { continuation in
            OIDAuthorizationService.perform(tokenRequest) { tokenResponse, error in
                guard let tokenResponse, let accessToken = tokenResponse.accessToken else {
                    let underlyingError: Error? = error
                    continuation.resume(throwing: underlyingError ?? MCPOAuthError.tokenExchangeFailed)
                    return
                }
                let credentials = MCPServerOAuthCredentials(
                    accessToken: accessToken,
                    refreshToken: tokenResponse.refreshToken
                )
                self.keychainManager.setMCPServerOAuthCredentials(
                    accessToken: credentials.accessToken,
                    refreshToken: credentials.refreshToken,
                    serverId: serverId
                )
                var updatedMetadata = metadata ?? MCPServerOAuthMetadata(
                    authorizationEndpoint: serviceConfiguration.authorizationEndpoint.absoluteString,
                    tokenEndpoint: serviceConfiguration.tokenEndpoint.absoluteString,
                    issuer: serviceConfiguration.issuer?.absoluteString,
                    accessTokenExpirationDate: nil
                )
                updatedMetadata.accessTokenExpirationDate = tokenResponse.accessTokenExpirationDate
                self.settingsManager.setPersonalMCPServerOAuthMetadata(updatedMetadata, serverId: serverId)
                continuation.resume(returning: credentials)
            }
        }
    }

    func signOut(serverId: String) {
        keychainManager.deleteMCPServerOAuthCredentials(serverId: serverId)
        settingsManager.setPersonalMCPServerOAuthMetadata(nil, serverId: serverId)
    }

    /// Completes a pending authorization flow when its callback URL arrives through the app's
    /// URL scheme instead of the authentication session.
    func handleCallbackURL(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let state = components.queryItems?.first(where: { $0.name == "state" })?.value,
              let flow = pendingFlows[state], flow.continuation != nil else { return }
        try? flow.session.resumeExternalUserAgentFlow(url)
    }
}

// MARK: - Private

private extension MCPOAuthManager {
    struct PendingOAuthFlow {
        let serverId: String
        let session: any OIDExternalUserAgentSession
        var continuation: CheckedContinuation<MCPServerOAuthCredentials, Error>?
    }

    func makeAuthorizationCallback(
        serverId: String,
        flowState: String
    ) -> OIDAuthStateAuthorizationCallback {
        { authState, error in
            Task { @MainActor [weak self] in
                guard let self,
                      var flow = self.pendingFlows[flowState],
                      let pendingContinuation = flow.continuation else { return }
                flow.continuation = nil
                self.pendingFlows[flowState] = flow
                if let authState {
                    let credentials = self.storeCredentials(from: authState, serverId: serverId)
                    pendingContinuation.resume(returning: credentials)
                } else {
                    let underlyingError: Error? = error
                    pendingContinuation.resume(
                        throwing: underlyingError ?? MCPOAuthError.tokenExchangeFailed
                    )
                }
            }
        }
    }

    func prepareAuthorization(
        server: MCPServerConfiguration,
        resourceMetadataURL: URL?,
        serverId: String
    ) async throws -> (request: OIDAuthorizationRequest, flowState: String) {
        let discoveryURL = try await resolveDiscoveryURL(
            serverURL: server.url,
            resourceMetadataURL: resourceMetadataURL
        )
        let endpoints = try await discoverEndpoints(discoveryURL: discoveryURL)
        let serviceConfiguration = OIDServiceConfiguration(
            authorizationEndpoint: endpoints.authorizationEndpoint,
            tokenEndpoint: endpoints.tokenEndpoint,
            issuer: endpoints.issuer,
            registrationEndpoint: endpoints.registrationEndpoint
        )
        let redirectURL = Self.oauthRedirectURL()
        let client = try await resolveOAuthClient(
            registrationEndpoint: endpoints.registrationEndpoint,
            serviceConfiguration: serviceConfiguration,
            redirectURL: redirectURL,
            serverId: serverId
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

    func resolveRefreshServiceConfiguration(
        server: MCPServerConfiguration,
        metadata: MCPServerOAuthMetadata?
    ) async throws -> OIDServiceConfiguration {
        if let metadata,
           let authorizationEndpoint = URL(string: metadata.authorizationEndpoint),
           let tokenEndpoint = URL(string: metadata.tokenEndpoint) {
            return OIDServiceConfiguration(
                authorizationEndpoint: authorizationEndpoint,
                tokenEndpoint: tokenEndpoint,
                issuer: metadata.issuer.flatMap { URL(string: $0) },
                registrationEndpoint: nil
            )
        }
        let discoveryURL = try await resolveDiscoveryURL(serverURL: server.url, resourceMetadataURL: nil)
        let endpoints = try await discoverEndpoints(discoveryURL: discoveryURL)
        return OIDServiceConfiguration(
            authorizationEndpoint: endpoints.authorizationEndpoint,
            tokenEndpoint: endpoints.tokenEndpoint,
            issuer: endpoints.issuer,
            registrationEndpoint: endpoints.registrationEndpoint
        )
    }

    func storeCredentials(
        from authState: OIDAuthState,
        serverId: String
    ) -> MCPServerOAuthCredentials {
        let tokenResponse = authState.lastTokenResponse
        let credentials = MCPServerOAuthCredentials(
            accessToken: tokenResponse?.accessToken ?? "",
            refreshToken: tokenResponse?.refreshToken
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
            accessTokenExpirationDate: tokenResponse?.accessTokenExpirationDate
        )
        settingsManager.setPersonalMCPServerOAuthMetadata(metadata, serverId: serverId)
        return credentials
    }

    func resolveDiscoveryURL(
        serverURL: String,
        resourceMetadataURL: URL?
    ) async throws -> URL {
        var authorizationServerBase: URL?
        if let resourceMetadataURL {
            authorizationServerBase = try await authorizationServer(fromResourceMetadataAt: resourceMetadataURL)
        }
        let baseURL: URL
        if let authorizationServerBase {
            baseURL = authorizationServerBase
        } else {
            baseURL = try validatedServerURL(serverURL)
        }
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw MCPOAuthError.invalidServerURL
        }
        components.path = "/.well-known/oauth-authorization-server"
        components.query = nil
        components.fragment = nil
        guard let discoveryURL = components.url else { throw MCPOAuthError.invalidServerURL }
        return discoveryURL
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

    func authorizationServer(fromResourceMetadataAt url: URL) async throws -> URL? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MCPOAuthError.discoveryFailed
        }
        guard let metadata = try? JSONDecoder().decode(ResourceMetadata.self, from: data),
              let firstServer = metadata.authorizationServers?.first,
              !firstServer.isEmpty else { return nil }
        return URL(string: firstServer)
    }

    func discoverEndpoints(discoveryURL: URL) async throws -> DiscoveredOAuthEndpoints {
        try await withCheckedThrowingContinuation { continuation in
            OIDAuthorizationService.discoverConfiguration(forDiscoveryURL: discoveryURL) { configuration, error in
                guard let configuration else {
                    let underlyingError: Error? = error
                    continuation.resume(throwing: underlyingError ?? MCPOAuthError.discoveryFailed)
                    return
                }
                let endpoints = DiscoveredOAuthEndpoints(
                    authorizationEndpoint: configuration.authorizationEndpoint,
                    tokenEndpoint: configuration.tokenEndpoint,
                    registrationEndpoint: configuration.registrationEndpoint,
                    issuer: configuration.issuer
                )
                continuation.resume(returning: endpoints)
            }
        }
    }

    func resolveOAuthClient(
        registrationEndpoint: URL?,
        serviceConfiguration: OIDServiceConfiguration,
        redirectURL: URL,
        serverId: String
    ) async throws -> MCPServerOAuthClient {
        if let client = keychainManager.getMCPServerOAuthClient(serverId: serverId) {
            return client
        }
        guard let registrationEndpoint else {
            let client = MCPServerOAuthClient(clientID: UUID().uuidString, clientSecret: nil)
            keychainManager.setMCPServerOAuthClient(
                clientID: client.clientID,
                clientSecret: nil,
                serverId: serverId
            )
            return client
        }
        let registrationRequest = OIDRegistrationRequest(
            configuration: serviceConfiguration,
            redirectURIs: [redirectURL],
            responseTypes: nil,
            grantTypes: nil,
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

    static func oauthRedirectURL() -> URL {
        guard let url = URL(string: "openclient://oauth-callback") else {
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

private struct ResourceMetadata: Decodable {
    let authorizationServers: [String]?

    enum CodingKeys: String, CodingKey {
        case authorizationServers = "authorization_servers"
    }
}

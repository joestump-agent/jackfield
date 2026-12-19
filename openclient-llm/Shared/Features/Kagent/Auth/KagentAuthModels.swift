//
//  KagentAuthModels.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentAuthError

nonisolated enum KagentAuthError: LocalizedError, Sendable, Equatable {
    case invalidServerURL
    case clientNotConfigured
    case discoveryFailed
    /// The discovery document names an issuer other than the one configured.
    case issuerMismatch
    case signInCancelled
    case signInFailed
    case signInRequired
    case presentationUnavailable
    case principalUnavailable
    /// No answer came back from the kagent server: the request failed before any HTTP status.
    case serverUnreachable

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            String(localized: "The kagent server URL is not valid.")
        case .clientNotConfigured:
            String(localized: "Enter the OAuth client ID for this kagent server before signing in.")
        case .discoveryFailed:
            String(localized: "The sign-in provider's configuration could not be loaded.")
        case .issuerMismatch:
            String(localized: "The sign-in provider's configuration names a different issuer. Check the server URL and the sign-in provider URL.")
        case .signInCancelled:
            String(localized: "Sign-in was cancelled.")
        case .signInFailed:
            String(localized: "The sign-in provider could not complete sign-in.")
        case .signInRequired:
            String(localized: "Sign in to the kagent server from Settings > Agents.")
        case .presentationUnavailable:
            String(localized: "The sign-in window could not be presented. Try again.")
        case .principalUnavailable:
            String(localized: "The kagent server could not confirm the signed-in user.")
        case .serverUnreachable:
            String(localized: "The kagent server could not be reached. Check the server URL and your connection.")
        }
    }
}

// MARK: - Token models

nonisolated struct KagentOIDCConfiguration: Equatable, Sendable {
    let issuer: URL
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let revocationEndpoint: URL?
}

nonisolated struct KagentTokenSet: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let expirationDate: Date?
}

nonisolated struct KagentAuthorizationRequest: Equatable, Sendable {
    let configuration: KagentOIDCConfiguration
    let clientID: String
    let redirectURL: URL
    let scopes: [String]
}

nonisolated struct KagentRefreshRequest: Equatable, Sendable {
    let configuration: KagentOIDCConfiguration
    let clientID: String
    let refreshToken: String
}

/// The identity kagent reports for the signed-in user through `GetCurrentUser`.
nonisolated struct KagentPrincipal: Equatable, Sendable {
    var id: String?
    var label: String
}

// MARK: - KagentAccessTokenProvider

/// Supplies access tokens to the kagent transport. Tokens are only returned for the server origin
/// they were issued for.
///
/// The caller names the origin it is about to send the token to, in the form
/// `KagentServerAddress.origin(of:)` returns. A client outlives a change of the configured server,
/// so the origin a request goes to is not always the configured one: without it, a client built
/// for the previous server would be handed the token of the new one.
protocol KagentAccessTokenProvider: Sendable {
    /// Returns an access token issued for `origin`, refreshing it when it has expired.
    /// - throws: `KagentAuthError.signInRequired` when there is no session for `origin`.
    func validAccessToken(for origin: String) async throws -> String

    /// Returns a replacement after the server at `origin` rejected `accessToken`, refreshing once.
    /// - throws: `KagentAuthError.signInRequired` when there is no session for `origin`.
    func accessToken(replacing accessToken: String, for origin: String) async throws -> String
}

// MARK: - KagentClientRegistration

/// Supplies the public OAuth client ID for an issuer.
protocol KagentClientRegistration: Sendable {
    func clientID(for issuer: URL) async throws -> String
}

/// Pocket ID has no dynamic client registration, so Jackfield is a static public client: the user
/// registers it once in Pocket ID and pastes the client ID into Settings. The ID is not a secret.
struct KagentStaticClientRegistration: KagentClientRegistration {
    let settingsManager: SettingsManagerProtocol

    func clientID(for issuer: URL) async throws -> String {
        let clientID = settingsManager.getKagentServerConfiguration().clientID
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { throw KagentAuthError.clientNotConfigured }
        return clientID
    }
}

// MARK: - KagentServerAddress

nonisolated enum KagentServerAddress {
    /// Trims whitespace, requires an `http` or `https` URL with a host and no credentials, and
    /// drops a trailing slash or a pasted `/api` suffix.
    static func normalizedBaseURL(from value: String) throws -> URL {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host?.isEmpty == false,
              // The server URL is a plain preference: a password in it would be stored and sent as one.
              url.user(percentEncoded: true) == nil,
              url.password(percentEncoded: true) == nil,
              !trimmed.contains(where: { $0.isWhitespace }) else {
            throw KagentAuthError.invalidServerURL
        }
        // The path stays percent-encoded: `URLComponents` traps when handed a decoded one.
        var path = url.path(percentEncoded: true)
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/api") { path.removeLast(4) }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw KagentAuthError.invalidServerURL
        }
        components.percentEncodedPath = path
        components.query = nil
        components.fragment = nil
        guard let normalized = components.url else { throw KagentAuthError.invalidServerURL }
        return normalized
    }

    /// `scheme://host[:port]` with the scheme and host lowercased and default ports omitted. Two
    /// URLs share an origin when this value is equal.
    static func origin(of url: URL) -> String {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        let defaultPort = scheme == "https" ? 443 : 80
        if let port = url.port, port != defaultPort {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    /// The issuer to discover OpenID Connect metadata for: the configured issuer, or the server
    /// origin when none is configured, because Pocket ID commonly serves its own origin.
    static func issuerURL(for configuration: KagentServerConfiguration, serverURL: URL) throws -> URL {
        let issuer = configuration.issuerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !issuer.isEmpty else {
            return URL(string: origin(of: serverURL)) ?? serverURL
        }
        guard let url = URL(string: issuer),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host?.isEmpty == false else {
            throw KagentAuthError.invalidServerURL
        }
        return url
    }
}

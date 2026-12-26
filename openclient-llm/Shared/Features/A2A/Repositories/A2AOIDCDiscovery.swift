//
//  A2AOIDCDiscovery.swift
//  openclient-llm
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

nonisolated protocol A2AOIDCDiscovering: Sendable {
    func discoverConfiguration(discoveryURL: URL) async throws -> A2AOIDCConfiguration
}

nonisolated struct A2AOIDCConfiguration: Equatable, Sendable {
    let issuer: URL
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let revocationEndpoint: URL?
    /// The scopes the document lists. Empty when it lists none, which the specification allows.
    var scopesSupported: [String] = []
}

/// Loads the OpenID Connect metadata from the discovery URL a card's security scheme names.
///
/// The card's `openIdConnectUrl` is already the discovery document's URL, so it is fetched as
/// given. OpenID Connect Discovery §4.3 then requires the document's `issuer` to be identical to
/// the issuer URL used as the prefix to `/.well-known/openid-configuration` to retrieve it.
/// The discovery URL and every endpoint the document returns must be https, with plain http
/// allowed only on a loopback host, because the sign-in credentials travel through them.
nonisolated struct A2AOIDCDiscovery: A2AOIDCDiscovering {
    private let session: URLSession
    private let timeoutInterval: TimeInterval

    init(session: URLSession = .shared, timeoutInterval: TimeInterval = 30) {
        self.session = session
        self.timeoutInterval = timeoutInterval
    }

    func discoverConfiguration(discoveryURL: URL) async throws -> A2AOIDCConfiguration {
        guard Self.isSecureTransport(discoveryURL) else {
            throw A2AError.invalidURL
        }
        let metadata = try await fetch(discoveryURL)
        guard let configuration = metadata.configuration else {
            throw A2AError.invalidResponse
        }
        // OpenID Connect Discovery §4.3: the document's issuer is identical to the issuer URL
        // used as the prefix to /.well-known/openid-configuration to retrieve the document.
        let expectedFetchedURL = configuration.issuer.appending(path: ".well-known/openid-configuration")
        guard Self.urlsMatch(expectedFetchedURL, discoveryURL) else {
            throw A2AError.invalidResponse
        }
        return configuration
    }

    private func fetch(_ url: URL) async throws -> DiscoveryMetadata {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request, delegate: ServerRequestRedirectDelegate.shared)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw A2AError.authenticationRequired
        }
        return try JSONDecoder().decode(DiscoveryMetadata.self, from: data)
    }

    /// Whether a URL may carry sign-in traffic: https anywhere, or plain http only on a
    /// loopback host, where local testing needs it.
    static func isSecureTransport(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        switch scheme {
        case "https": return true
        case "http": return isLoopbackHost(host)
        default: return false
        }
    }

    /// Whether a hostname is a loopback host: `localhost` with an optional trailing dot, the
    /// IPv6 literal `::1`, or an IPv4 address in 127.0.0.0/8. A hostname that merely starts
    /// with `127.` is not a loopback address.
    private static func isLoopbackHost(_ host: String) -> Bool {
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        return name == "localhost" || name == "::1" || isIPv4Loopback(name)
    }

    /// Whether the host is a strict dotted-quad IPv4 literal whose first octet is 127: four
    /// numeric octets, each 0...255.
    private static func isIPv4Loopback(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return false }
        var values: [Int] = []
        for octet in octets {
            guard octet.count <= 3, octet.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(octet), value <= 255 else { return false }
            values.append(value)
        }
        return values[0] == 127
    }

    /// Whether two URLs name the same resource: scheme and host compare without case (RFC 3986
    /// §6.2.1), an explicit default port names the same authority, and one trailing slash carries
    /// no meaning. Query and fragment stay significant.
    static func urlsMatch(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = normalized(lhs), let right = normalized(rhs) else { return false }
        return left == right
    }

    private static func normalized(_ url: URL) -> String? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.query == nil, components.fragment == nil else { return nil }
        var path = components.percentEncodedPath
        if path.hasSuffix("/") { path.removeLast() }
        components.scheme = scheme
        components.host = host
        components.percentEncodedPath = path
        if let port = components.port, port == defaultPort(forScheme: scheme) { components.port = nil }
        return components.string
    }

    private static func defaultPort(forScheme scheme: String) -> Int? {
        switch scheme {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }
}

// MARK: - DiscoveryMetadata

private nonisolated struct DiscoveryMetadata: Decodable {
    let issuer: String
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let revocationEndpoint: String?
    let scopesSupported: [String]?

    enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case revocationEndpoint = "revocation_endpoint"
        case scopesSupported = "scopes_supported"
    }

    var configuration: A2AOIDCConfiguration? {
        guard let issuer = webURL(issuer),
              let authorizationEndpoint = webURL(authorizationEndpoint),
              let tokenEndpoint = webURL(tokenEndpoint) else { return nil }
        // A document that names a revocation endpoint must carry one Jackfield can use, so an
        // unusable one fails the document instead of silently dropping revocation.
        guard let revocationEndpoint else {
            return A2AOIDCConfiguration(
                issuer: issuer,
                authorizationEndpoint: authorizationEndpoint,
                tokenEndpoint: tokenEndpoint,
                revocationEndpoint: nil,
                scopesSupported: scopesSupported ?? []
            )
        }
        guard let revocation = webURL(revocationEndpoint) else { return nil }
        return A2AOIDCConfiguration(
            issuer: issuer,
            authorizationEndpoint: authorizationEndpoint,
            tokenEndpoint: tokenEndpoint,
            revocationEndpoint: revocation,
            scopesSupported: scopesSupported ?? []
        )
    }

    /// A URL usable for an OpenID Connect endpoint: https with a host, or plain http only on a
    /// loopback host.
    private func webURL(_ value: String) -> URL? {
        guard let url = URL(string: value), A2AOIDCDiscovery.isSecureTransport(url) else { return nil }
        return url
    }
}

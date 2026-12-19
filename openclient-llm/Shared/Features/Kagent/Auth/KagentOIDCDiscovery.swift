//
//  KagentOIDCDiscovery.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated protocol KagentOIDCDiscovering: Sendable {
    func discoverConfiguration(issuer: URL) async throws -> KagentOIDCConfiguration
}

/// Loads the OpenID Connect metadata of an issuer instead of hardcoding Pocket ID's endpoints.
nonisolated struct KagentOIDCDiscovery: KagentOIDCDiscovering {
    // MARK: - Properties

    private let session: URLSession
    private let timeoutInterval: TimeInterval

    // MARK: - Init

    init(session: URLSession = .shared, timeoutInterval: TimeInterval = 30) {
        self.session = session
        self.timeoutInterval = timeoutInterval
    }

    // MARK: - Public

    func discoverConfiguration(issuer: URL) async throws -> KagentOIDCConfiguration {
        var sawDocument = false
        for candidate in Self.metadataURLs(issuer: issuer) {
            guard let metadata: ProviderMetadata = try await fetch(candidate),
                  let configuration = metadata.configuration else { continue }
            sawDocument = true
            // OpenID Connect Discovery requires the document's issuer to be identical to the
            // issuer it was fetched for; a mismatched document may name another party's endpoints.
            guard Self.issuersMatch(issuer, configuration.issuer) else { continue }
            return configuration
        }
        throw sawDocument ? KagentAuthError.issuerMismatch : KagentAuthError.discoveryFailed
    }

    /// The issuer the document names must be the issuer it was fetched for. Scheme and host are
    /// case-insensitive in a URI (RFC 3986 section 6.2.1) and an explicit default port names the
    /// same authority; path, query, and user info stay significant. One trailing slash carries no
    /// meaning in an issuer identifier, but more than one changes the path. Query and fragment are
    /// forbidden in an issuer by OpenID Connect Discovery, so their presence never matches.
    static func issuersMatch(_ expected: URL, _ actual: URL) -> Bool {
        guard let lhs = normalizedIssuer(expected), let rhs = normalizedIssuer(actual) else { return false }
        return lhs == rhs
    }

    private static func normalizedIssuer(_ url: URL) -> String? {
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

    /// OpenID Connect Discovery appends the well-known path to the issuer; RFC 8414 inserts it
    /// before the issuer path.
    static func metadataURLs(issuer: URL) -> [URL] {
        var path = issuer.path(percentEncoded: true)
        while path.hasSuffix("/") { path.removeLast() }
        var urls = [issuer.appendingPathComponent(".well-known/openid-configuration")]
        if !path.isEmpty, var components = URLComponents(url: issuer, resolvingAgainstBaseURL: false) {
            components.percentEncodedPath = "/.well-known/oauth-authorization-server\(path)"
            components.query = nil
            components.fragment = nil
            urls.append(contentsOf: components.url.map { [$0] } ?? [])
        }
        return urls
    }
}

// MARK: - Private

private extension KagentOIDCDiscovery {
    /// Returns `nil` when the document is absent or unusable so the caller can try the next location.
    func fetch(_ url: URL) async throws -> ProviderMetadata? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(
            for: request, delegate: ServerRequestRedirectDelegate.shared
        )
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(ProviderMetadata.self, from: data)
    }
}

private nonisolated struct ProviderMetadata: Decodable {
    let issuer: String?
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let revocationEndpoint: String?

    enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case revocationEndpoint = "revocation_endpoint"
    }

    var configuration: KagentOIDCConfiguration? {
        guard let issuer = issuer.flatMap(webURL),
              let authorizationEndpoint = webURL(authorizationEndpoint),
              let tokenEndpoint = webURL(tokenEndpoint) else { return nil }
        return KagentOIDCConfiguration(
            issuer: issuer,
            authorizationEndpoint: authorizationEndpoint,
            tokenEndpoint: tokenEndpoint,
            revocationEndpoint: revocationEndpoint.flatMap(webURL)
        )
    }

    private func webURL(_ value: String) -> URL? {
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host?.isEmpty == false else { return nil }
        return url
    }
}

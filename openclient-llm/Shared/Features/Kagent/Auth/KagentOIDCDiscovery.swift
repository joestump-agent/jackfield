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

    /// The issuer the document names must be the issuer it was fetched for. A trailing slash is
    /// the only tolerated difference: it carries no meaning in an issuer identifier.
    static func issuersMatch(_ expected: URL, _ actual: URL) -> Bool {
        func normalized(_ url: URL) -> String {
            var value = url.absoluteString
            while value.hasSuffix("/") { value.removeLast() }
            return value
        }
        return normalized(expected) == normalized(actual)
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

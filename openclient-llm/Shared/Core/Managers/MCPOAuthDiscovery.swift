//
//  MCPOAuthDiscovery.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - DiscoveredOAuthEndpoints

nonisolated struct DiscoveredOAuthEndpoints: Equatable, Sendable {
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let registrationEndpoint: URL?
    let issuer: URL?
}

// MARK: - MCPOAuthDiscovery

/// Locates the authorization server of an MCP server and loads its RFC 8414 metadata.
///
/// AppAuth's own discovery parser rejects documents without the OpenID Connect fields `jwks_uri`,
/// `subject_types_supported` and `id_token_signing_alg_values_supported`. OAuth-only authorization servers do not
/// publish them, so the metadata is decoded here and handed to AppAuth as explicit endpoints.
nonisolated struct MCPOAuthDiscovery: Sendable {
    // MARK: - Properties

    private let session: URLSession
    private let timeoutInterval: TimeInterval

    // MARK: - Init

    init(session: URLSession = .shared, timeoutInterval: TimeInterval = 30) {
        self.session = session
        self.timeoutInterval = timeoutInterval
    }

    // MARK: - Public

    func discoverEndpoints(serverURL: URL) async throws -> DiscoveredOAuthEndpoints {
        let issuer = try await authorizationServerURL(for: serverURL)
        for candidate in Self.authorizationServerMetadataURLs(issuer: issuer) {
            guard let metadata: AuthorizationServerMetadata = try await fetch(candidate),
                  let endpoints = metadata.endpoints else { continue }
            return endpoints
        }
        throw MCPOAuthError.discoveryFailed
    }

    /// Extracts `resource_metadata` from a `WWW-Authenticate` challenge (RFC 9728).
    static func resourceMetadataURL(fromChallenge value: String) -> URL? {
        guard let range = value.range(of: "resource_metadata=", options: .caseInsensitive) else { return nil }
        let remainder = value[range.upperBound...]
        let rawURL: Substring
        if remainder.first == "\"" {
            rawURL = remainder.dropFirst().prefix { $0 != "\"" }
        } else {
            rawURL = remainder.prefix { $0 != "," && !$0.isWhitespace }
        }
        return URL(string: String(rawURL)).flatMap { isWebURL($0) ? $0 : nil }
    }

    /// RFC 8414 inserts the well-known segment before the issuer path; OpenID Connect providers may append it.
    static func authorizationServerMetadataURLs(issuer: URL) -> [URL] {
        let path = normalizedPath(of: issuer)
        var paths = [
            "/.well-known/oauth-authorization-server\(path)",
            "/.well-known/openid-configuration\(path)"
        ]
        if !path.isEmpty { paths.append("\(path)/.well-known/openid-configuration") }
        return paths.compactMap { url(replacingPathOf: issuer, with: $0) }
    }
}

// MARK: - Private

private nonisolated extension MCPOAuthDiscovery {
    func authorizationServerURL(for serverURL: URL) async throws -> URL {
        var candidates: [URL] = []
        if let challenged = try await challengedResourceMetadataURL(serverURL: serverURL) {
            candidates.append(challenged)
        }
        let path = Self.normalizedPath(of: serverURL)
        let wellKnownPaths = ["/.well-known/oauth-protected-resource\(path)", "/.well-known/oauth-protected-resource"]
        for wellKnownPath in wellKnownPaths {
            guard let url = Self.url(replacingPathOf: serverURL, with: wellKnownPath),
                  !candidates.contains(url) else { continue }
            candidates.append(url)
        }
        for candidate in candidates {
            guard let metadata: ResourceMetadata = try await fetch(candidate),
                  let server = metadata.authorizationServers?.lazy.compactMap({ URL(string: $0) })
                    .first(where: Self.isWebURL) else { continue }
            return server
        }
        // Servers without protected resource metadata act as their own authorization server at the origin.
        guard let origin = Self.url(replacingPathOf: serverURL, with: "") else {
            throw MCPOAuthError.invalidServerURL
        }
        return origin
    }

    func challengedResourceMetadataURL(serverURL: URL) async throws -> URL? {
        var request = URLRequest(url: serverURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(MCPJSONRPCRequest(id: 1, method: "ping", params: nil))
        let (bytes, response) = try await session.bytes(
            for: request, delegate: ServerRequestRedirectDelegate.shared
        )
        // Only the challenge header matters; do not wait for a body that may be an open event stream.
        bytes.task.cancel()
        guard let http = response as? HTTPURLResponse, http.statusCode == 401 else { return nil }
        return http.value(forHTTPHeaderField: "WWW-Authenticate").flatMap(Self.resourceMetadataURL)
    }

    /// Returns `nil` when the document is absent or unusable so the caller can try the next location.
    func fetch<Document: Decodable>(_ url: URL) async throws -> Document? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(Document.self, from: data)
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme) && url.host?.isEmpty == false
    }

    static func normalizedPath(of url: URL) -> String {
        var path = url.path(percentEncoded: true)
        while path.hasSuffix("/") { path.removeLast() }
        return path
    }

    static func url(replacingPathOf url: URL, with path: String) -> URL? {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        components?.percentEncodedPath = path
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }
}

// MARK: - Metadata documents

private nonisolated struct ResourceMetadata: Decodable {
    let authorizationServers: [String]?

    enum CodingKeys: String, CodingKey {
        case authorizationServers = "authorization_servers"
    }
}

private nonisolated struct AuthorizationServerMetadata: Decodable {
    let issuer: String?
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let registrationEndpoint: String?

    enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case registrationEndpoint = "registration_endpoint"
    }

    var endpoints: DiscoveredOAuthEndpoints? {
        guard let authorizationURL = webURL(authorizationEndpoint),
              let tokenURL = webURL(tokenEndpoint) else { return nil }
        return DiscoveredOAuthEndpoints(
            authorizationEndpoint: authorizationURL,
            tokenEndpoint: tokenURL,
            registrationEndpoint: registrationEndpoint.flatMap(webURL),
            issuer: issuer.flatMap(webURL)
        )
    }

    private func webURL(_ value: String) -> URL? {
        URL(string: value).flatMap { MCPOAuthDiscovery.isWebURL($0) ? $0 : nil }
    }
}

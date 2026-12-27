//
//  A2AAuthenticatedTransport.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AAuthenticatedTransport

nonisolated struct A2AAuthenticatedTransport: A2ATransport {
    private let base: any A2ATransport
    private let headerProvider: @Sendable () async throws -> A2ARequestHeader?
    private let origin: String

    init(
        base: any A2ATransport = URLSessionA2ATransport(),
        origin: String,
        headerProvider: @escaping @Sendable () async throws -> A2ARequestHeader?
    ) {
        self.base = base
        self.origin = origin
        self.headerProvider = headerProvider
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await base.data(for: try await authenticatedRequest(from: request))
    }

    func bytes(for request: URLRequest) async throws -> (A2AByteStream, HTTPURLResponse) {
        try await base.bytes(for: try await authenticatedRequest(from: request))
    }

    private func authenticatedRequest(from request: URLRequest) async throws -> URLRequest {
        guard let requestURL = request.url else { throw A2AError.invalidURL }
        guard A2AAgentOrigin.originString(from: requestURL) == origin else {
            throw A2AError.authenticationRequired
        }
        guard let header = try await headerProvider() else { return request }
        var request = request
        switch header.location {
        case .header:
            request.setValue(header.value, forHTTPHeaderField: header.name)
        case .query:
            guard var components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false) else {
                throw A2AError.invalidURL
            }
            var queryItems = components.queryItems ?? []
            queryItems.append(URLQueryItem(name: header.name, value: header.value))
            components.queryItems = queryItems
            // Many servers read a query as form-encoded, where `+` means a space, so the key
            // carries `+` as %2B. Percent-encoding leaves every other `+` a literal one, so
            // replacing them all is safe.
            guard let encoded = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
            else {
                throw A2AError.invalidURL
            }
            components.percentEncodedQuery = encoded
            guard let url = components.url else { throw A2AError.invalidURL }
            request.url = url
        case .cookie:
            // A value holding `;` would end the cookie early, so it is percent-encoded with
            // the characters RFC 6265 cookie values allow unquoted.
            let value = header.value.addingPercentEncoding(withAllowedCharacters: Self.cookieValueCharacters)
                ?? header.value
            request.setValue("\(header.name)=\(value)", forHTTPHeaderField: "Cookie")
        }
        return request
    }
}

// MARK: - Private

private extension A2AAuthenticatedTransport {
    /// The characters RFC 6265 cookie values allow unquoted: every printable ASCII octet
    /// except `"`, `,`, `;`, `\`, and the control characters and DEL.
    static var cookieValueCharacters: CharacterSet {
        var allowed = CharacterSet(charactersIn: "!#$%&'()*+-./0123456789:<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[")
        allowed.formUnion(CharacterSet(charactersIn: "]^_`abcdefghijklmnopqrstuvwxyz{|}~"))
        return allowed
    }
}

// MARK: - A2ARequestHeader

nonisolated struct A2ARequestHeader: Equatable, Sendable {
    /// Where an API key travels: set as a header field, appended to the URL's query, or sent as a
    /// Cookie header. Bearer and OpenID Connect tokens always travel as the `Authorization` field.
    enum Location: Equatable, Sendable {
        case header
        case query
        case cookie
    }

    let name: String
    let value: String
    var location: Location = .header
}

// MARK: - A2AAgentOrigin

nonisolated enum A2AAgentOrigin {
    static func originString(from url: URL) -> String {
        var components = URLComponents()
        components.scheme = url.scheme?.lowercased()
        components.host = url.host?.lowercased()
        components.port = url.port
        if let port = components.port,
           (components.scheme == "http" && port == 80) || (components.scheme == "https" && port == 443) {
            components.port = nil
        }
        return components.string ?? ""
    }
}

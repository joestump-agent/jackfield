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
            guard let url = components.url else { throw A2AError.invalidURL }
            request.url = url
        case .cookie:
            request.setValue("\(header.name)=\(header.value)", forHTTPHeaderField: "Cookie")
        }
        return request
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
        return components.string ?? ""
    }
}

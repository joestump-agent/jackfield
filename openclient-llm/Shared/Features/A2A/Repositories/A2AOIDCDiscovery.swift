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
    func discoverConfiguration(issuer: URL) async throws -> A2AOIDCConfiguration
}

nonisolated struct A2AOIDCConfiguration: Equatable, Sendable {
    let issuer: URL
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let revocationEndpoint: URL?
}

nonisolated struct A2AOIDCDiscovery: A2AOIDCDiscovering {
    func discoverConfiguration(issuer: URL) async throws -> A2AOIDCConfiguration {
        let discoveryURL = issuer.appending(path: ".well-known/openid-configuration")
        let (data, response) = try await URLSession.shared.data(from: discoveryURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw A2AError.authenticationRequired
        }
        let metadata = try JSONDecoder().decode(Metadata.self, from: data)
        guard metadata.issuer == issuer.absoluteString,
              let authorizationEndpoint = URL(string: metadata.authorizationEndpoint),
              let tokenEndpoint = URL(string: metadata.tokenEndpoint) else {
            throw A2AError.invalidResponse
        }
        return A2AOIDCConfiguration(
            issuer: issuer,
            authorizationEndpoint: authorizationEndpoint,
            tokenEndpoint: tokenEndpoint,
            revocationEndpoint: metadata.revocationEndpoint.flatMap(URL.init(string:))
        )
    }

    private struct Metadata: Decodable {
        let issuer: String
        let authorizationEndpoint: String
        let tokenEndpoint: String
        let revocationEndpoint: String?

        enum CodingKeys: String, CodingKey {
            case issuer
            case authorizationEndpoint = "authorization_endpoint"
            case tokenEndpoint = "token_endpoint"
            case revocationEndpoint = "revocation_endpoint"
        }
    }
}

//
//  A2AAgentRecord.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import CryptoKit
import Foundation

// MARK: - A2AAgentRecord

nonisolated struct A2AAgentRecord: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let cardURL: String
    let endpointURL: String
    let tenant: String
    let name: String
    let description: String
    let skills: [A2AAgentSkillRecord]
    let authentication: A2AAgentAuthentication
    let headerName: String?
    let securitySchemeName: String?
    let cardOpenIDConnectURL: String?
    /// The card's `capabilities.streaming`. An agent that does not stream refuses both streaming
    /// operations, so its turns are polled instead.
    let supportsStreaming: Bool
    /// The scopes the chosen security requirement asked for, in the card's order.
    let scopes: [String]
    /// Where an API key travels: `"header"`, `"query"` or `"cookie"`, per the card's scheme.
    let apiKeyLocation: String?
    /// Which of the sign-in's tokens this agent's endpoint is sent.
    let signInToken: A2ASignInToken
    /// Ids this record carried before its id became the one derived from its card. Agent chats
    /// written with those ids stay findable on a device that re-keyed the record.
    let legacyIDs: [String]

    init(
        id: String? = nil,
        cardURL: String,
        endpointURL: String,
        tenant: String,
        name: String,
        description: String,
        skills: [A2AAgentSkillRecord],
        authentication: A2AAgentAuthentication,
        headerName: String? = nil,
        securitySchemeName: String? = nil,
        cardOpenIDConnectURL: String? = nil,
        supportsStreaming: Bool = true,
        scopes: [String] = [],
        apiKeyLocation: String? = nil,
        signInToken: A2ASignInToken = .accessToken,
        legacyIDs: [String] = []
    ) {
        self.id = id ?? Self.stableID(cardURL: cardURL, tenant: tenant)
        self.cardURL = cardURL
        self.endpointURL = endpointURL
        self.tenant = tenant
        self.name = name
        self.description = description
        self.skills = skills
        self.authentication = authentication
        self.headerName = headerName
        self.securitySchemeName = securitySchemeName
        self.cardOpenIDConnectURL = cardOpenIDConnectURL
        self.supportsStreaming = supportsStreaming
        self.scopes = scopes
        self.apiKeyLocation = apiKeyLocation
        self.signInToken = signInToken
        self.legacyIDs = legacyIDs
    }

    /// A record saved before the streaming capability was kept decodes as streaming, which is how
    /// every agent was reached until then. A record saved before the id was derived from the card
    /// decodes without legacy ids, and one saved before the token could be chosen sends the access
    /// token.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        cardURL = try container.decode(String.self, forKey: .cardURL)
        endpointURL = try container.decode(String.self, forKey: .endpointURL)
        tenant = try container.decode(String.self, forKey: .tenant)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decode(String.self, forKey: .description)
        skills = try container.decode([A2AAgentSkillRecord].self, forKey: .skills)
        authentication = try container.decode(A2AAgentAuthentication.self, forKey: .authentication)
        headerName = try container.decodeIfPresent(String.self, forKey: .headerName)
        securitySchemeName = try container.decodeIfPresent(String.self, forKey: .securitySchemeName)
        cardOpenIDConnectURL = try container.decodeIfPresent(String.self, forKey: .cardOpenIDConnectURL)
        supportsStreaming = try container.decodeIfPresent(Bool.self, forKey: .supportsStreaming) ?? true
        scopes = try container.decodeIfPresent([String].self, forKey: .scopes) ?? []
        apiKeyLocation = try container.decodeIfPresent(String.self, forKey: .apiKeyLocation)
        signInToken = try container.decodeIfPresent(A2ASignInToken.self, forKey: .signInToken) ?? .accessToken
        legacyIDs = try container.decodeIfPresent([String].self, forKey: .legacyIDs) ?? []
    }
}

// MARK: - A2AAgentRecord Identity

nonisolated extension A2AAgentRecord {
    /// The id every device derives for the same agent: its card URL in the normalized form below
    /// and the tenant the endpoint names, hashed into a UUID. Two devices that add the same agent
    /// agree on the id without the agent records themselves being synchronized.
    static func stableID(cardURL: String, tenant: String) -> String {
        let seed = normalizedCardURL(cardURL)
        let digest = SHA256.hash(data: Data("\(seed)\n\(tenant)".utf8))
        let bytes = Array(digest.prefix(16))
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        )).uuidString
    }

    /// The id derived from this record's own card.
    var derivedID: String { Self.stableID(cardURL: cardURL, tenant: tenant) }

    /// Whether a sign-in made for one record is good for the other: the same agent, reached at the
    /// same origin and authenticated the same way by the same provider, with the same token.
    func sharesSignIn(with other: A2AAgentRecord) -> Bool {
        id == other.id
            && authentication == other.authentication
            && cardOpenIDConnectURL == other.cardOpenIDConnectURL
            && signInToken == other.signInToken
            && URL(string: endpointURL).map(A2AAgentOrigin.originString(from:))
                == URL(string: other.endpointURL).map(A2AAgentOrigin.originString(from:))
    }

    /// The card URL as the identity sees it: lowercased scheme and host, the scheme's default port
    /// dropped, query and fragment removed, and a trailing slash kept only where the path is the
    /// root. The same card reached through a server address and through its well-known URL
    /// normalizes to one string.
    static func normalizedCardURL(_ cardURL: String) -> String {
        let trimmed = cardURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed) else { return trimmed }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        if components.scheme == "https", components.port == 443 { components.port = nil }
        if components.scheme == "http", components.port == 80 { components.port = nil }
        components.query = nil
        components.fragment = nil
        if components.path.count > 1, components.path.hasSuffix("/") {
            components.path = String(components.path.dropLast())
        }
        return components.url?.absoluteString ?? trimmed
    }
}

// MARK: - A2AAgentRecord Lookup

nonisolated extension Array where Element == A2AAgentRecord {
    /// The record an agent id names: the one that carries the id, or the one that carried it
    /// before its id became the one derived from its card.
    func record(named agentID: String) -> A2AAgentRecord? {
        first(where: { $0.id == agentID }) ?? first(where: { $0.legacyIDs.contains(agentID) })
    }
}

// MARK: - A2AAgentSkillRecord

nonisolated struct A2AAgentSkillRecord: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let description: String
    let tags: [String]
}

// MARK: - A2ASignInToken

/// The token an OpenID Connect sign-in sends to an agent.
///
/// The access token is the default and what a resource server should get. Some gateways decide by
/// claims the provider puts only in the ID token, such as the person's groups, so the user can
/// choose to send that one instead.
nonisolated enum A2ASignInToken: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case accessToken
    case idToken
}

// MARK: - A2AHostSignIn

nonisolated struct A2AHostSignIn: Codable, Equatable, Sendable {
    let origin: String
    let issuer: String
    var token: A2ASignInToken

    init(origin: String, issuer: String, token: A2ASignInToken = .accessToken) {
        self.origin = origin
        self.issuer = issuer
        self.token = token
    }

    /// A setting saved before the token could be chosen sends the access token.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        origin = try container.decode(String.self, forKey: .origin)
        issuer = try container.decode(String.self, forKey: .issuer)
        token = try container.decodeIfPresent(A2ASignInToken.self, forKey: .token) ?? .accessToken
    }

    var openIDConnectURL: String {
        guard let url = URL(string: issuer) else { return issuer }
        return url.appending(path: ".well-known/openid-configuration").absoluteString
    }
}

// MARK: - A2AAgentAuthentication

nonisolated enum A2AAgentAuthentication: String, Codable, Equatable, Sendable {
    case none
    case apiKey
    case bearerToken
    case openIDConnect
}

// MARK: - A2AAgentCredential

nonisolated struct A2AAgentCredential: Codable, Equatable, Sendable {
    let token: String
    let origin: String
}

// MARK: - A2AAgentOIDCCredentials

nonisolated struct A2AAgentOIDCCredentials: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
    /// When the access token expires.
    let expirationDate: Date?
    let origin: String
    let issuer: String
    /// Kept only for an agent that is sent the ID token, with the expiry the token itself states.
    var idToken: String?
    var idTokenExpirationDate: Date?
}

// MARK: - A2AAgentOAuthMetadata

nonisolated struct A2AAgentOAuthMetadata: Codable, Equatable, Sendable {
    let issuer: String
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let revocationEndpoint: String?
}

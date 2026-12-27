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
    let legacyCredentialKeys: [String: String]
    let legacyCredentialKeySets: [String: [String]]?
    let legacyCredentialProvenance: [A2ACredentialKeyProvenance]?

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
        legacyIDs: [String] = [],
        legacyCredentialKeys: [String: String] = [:],
        legacyCredentialKeySets: [String: [String]]? = nil,
        legacyCredentialProvenance: [A2ACredentialKeyProvenance]? = nil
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
        self.legacyCredentialKeys = legacyCredentialKeys
        self.legacyCredentialKeySets = legacyCredentialKeySets
        self.legacyCredentialProvenance = legacyCredentialProvenance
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
        legacyCredentialKeys = try container.decodeIfPresent([String: String].self, forKey: .legacyCredentialKeys) ?? [:]
        legacyCredentialKeySets = try container.decodeIfPresent([String: [String]].self, forKey: .legacyCredentialKeySets)
        legacyCredentialProvenance = try container.decodeIfPresent([A2ACredentialKeyProvenance].self, forKey: .legacyCredentialProvenance)
    }
}

nonisolated enum A2AOIDCScopes {
    static let defaults = ["openid", "profile", "email", "offline_access"]

    static func effective(_ scopes: [String]) -> [String] {
        var result: [String] = []
        for scope in scopes.isEmpty ? defaults : scopes where !result.contains(scope) {
            result.append(scope)
        }
        if !result.contains("openid") { result.insert("openid", at: 0) }
        return result
    }

    static func canonical(_ scopes: [String]) -> [String] {
        effective(scopes).sorted()
    }

    static func fingerprint(_ scopes: [String]) -> String {
        let values = ["\(canonical(scopes).count)"] + canonical(scopes)
        return values.map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }
}

nonisolated struct A2ACredentialKeyProvenance: Codable, Equatable, Sendable {
    let agentID: String
    let credentialKey: String
    let identityKey: String
}

nonisolated struct A2ACredentialIdentity: Hashable, Sendable {
    enum Scheme: Hashable, Sendable {
        case apiKey(name: String, header: String, location: String)
        case bearerToken(name: String, header: String)
        case openIDConnect(issuer: String, scopes: [String])
    }

    let origin: String
    let scheme: Scheme

    init(origin: String, scheme: Scheme) {
        self.origin = origin
        if case .openIDConnect(let issuer, let scopes) = scheme {
            self.scheme = .openIDConnect(issuer: issuer, scopes: A2AOIDCScopes.canonical(scopes))
        } else {
            self.scheme = scheme
        }
    }

    var storageKey: String {
        let components: [String]
        switch scheme {
        case .apiKey(let name, let header, let location):
            components = [origin, "apiKey", name, header, location]
        case .bearerToken(let name, let header):
            components = [origin, "bearerToken", name, header]
        case .openIDConnect(let issuer, let scopes):
            let canonicalScopes = A2AOIDCScopes.canonical(scopes)
            components = [origin, "openIDConnect", issuer, "\(canonicalScopes.count)"] + canonicalScopes
        }
        return components.map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }

    static func make(
        endpointURL: String,
        authentication: A2AAgentAuthentication,
        headerName: String?,
        securitySchemeName: String?,
        cardOpenIDConnectURL: String?,
        apiKeyLocation: String? = nil,
        scopes: [String] = []
    ) -> A2ACredentialIdentity? {
        guard let url = URL(string: endpointURL) else { return nil }
        let origin = A2AAgentOrigin.originString(from: url)
        guard !origin.isEmpty else { return nil }
        let schemeName = securitySchemeName ?? authentication.rawValue
        switch authentication {
        case .none:
            return nil
        case .apiKey:
            guard let headerName, !headerName.isEmpty else { return nil }
            let location = apiKeyLocation?.lowercased() ?? "header"
            return A2ACredentialIdentity(
                origin: origin,
                scheme: .apiKey(name: schemeName, header: headerName, location: location)
            )
        case .bearerToken:
            return A2ACredentialIdentity(
                origin: origin,
                scheme: .bearerToken(name: schemeName, header: "Authorization")
            )
        case .openIDConnect:
            guard let issuer = A2AOIDCIssuer.normalized(cardOpenIDConnectURL ?? "") else { return nil }
            return A2ACredentialIdentity(
                origin: origin,
                scheme: .openIDConnect(issuer: issuer, scopes: scopes)
            )
        }
    }
}

nonisolated enum A2AOIDCIssuer {
    static func normalized(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              components.scheme != nil,
              components.host != nil,
              components.query == nil,
              components.fragment == nil else { return nil }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        if components.scheme == "https", components.port == 443 { components.port = nil }
        if components.scheme == "http", components.port == 80 { components.port = nil }
        var path = components.percentEncodedPath
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let discoverySuffix = "/.well-known/openid-configuration"
        if path.hasSuffix(discoverySuffix) {
            path = String(path.dropLast(discoverySuffix.count))
        }
        if path.isEmpty { path = "/" }
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        components.percentEncodedPath = path
        return components.url?.absoluteString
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

    var endpointOrigin: String? {
        guard let url = URL(string: endpointURL) else { return nil }
        let origin = A2AAgentOrigin.originString(from: url)
        return origin.isEmpty ? nil : origin
    }

    var credentialIdentity: A2ACredentialIdentity? {
        A2ACredentialIdentity.make(
            endpointURL: endpointURL,
            authentication: authentication,
            headerName: headerName,
            securitySchemeName: securitySchemeName,
            cardOpenIDConnectURL: cardOpenIDConnectURL,
            apiKeyLocation: apiKeyLocation,
            scopes: scopes
        )
    }

    var credentialKey: String? { credentialIdentity?.storageKey }

    /// Whether a sign-in made for one record is good for the other: the same credential identity,
    /// or the same unauthenticated agent, with the same token choice.
    func sharesSignIn(with other: A2AAgentRecord) -> Bool {
        guard signInToken == other.signInToken else { return false }
        if let identity = credentialIdentity, let otherIdentity = other.credentialIdentity {
            return identity == otherIdentity
        }
        return id == other.id && authentication == .none && other.authentication == .none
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
        let matches = filter { $0.id == agentID || $0.derivedID == agentID || $0.legacyIDs.contains(agentID) }
        return matches.count == 1 ? matches[0] : nil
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
    let credentialKey: String?

    init(token: String, origin: String, credentialKey: String? = nil) {
        self.token = token
        self.origin = origin
        self.credentialKey = credentialKey
    }
}

// MARK: - A2AAgentOIDCCredentials

nonisolated struct A2AAgentOIDCCredentials: Codable, Equatable, Hashable, Sendable {
    let accessToken: String
    let refreshToken: String?
    /// When the access token expires.
    let expirationDate: Date?
    let origin: String
    let issuer: String
    /// Kept only for an agent that is sent the ID token, with the expiry the token itself states.
    var idToken: String?
    var idTokenExpirationDate: Date?
    /// Who the sign-in is for, read from the ID token's claims when the sign-in or a refresh
    /// returned one. Shown on the Agents page; never sent anywhere.
    var principal: String?
}

// MARK: - A2AAgentOAuthMetadata

nonisolated struct A2AAgentOAuthMetadata: Codable, Equatable, Sendable {
    let issuer: String
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let revocationEndpoint: String?
}

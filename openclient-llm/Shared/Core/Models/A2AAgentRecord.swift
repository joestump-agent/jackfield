//
//  A2AAgentRecord.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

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

    init(
        id: String = UUID().uuidString,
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
        apiKeyLocation: String? = nil
    ) {
        self.id = id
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
    }

    /// A record saved before the streaming capability was kept decodes as streaming, which is how
    /// every agent was reached until then.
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
    }
}

// MARK: - A2AAgentSkillRecord

nonisolated struct A2AAgentSkillRecord: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let description: String
    let tags: [String]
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
    let expirationDate: Date?
    let origin: String
    let issuer: String
}

// MARK: - A2AAgentOAuthMetadata

nonisolated struct A2AAgentOAuthMetadata: Codable, Equatable, Sendable {
    let issuer: String
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let revocationEndpoint: String?
}

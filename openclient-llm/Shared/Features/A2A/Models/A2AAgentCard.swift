//
//  A2AAgentCard.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - A2AAgentInterface

/// One place an agent can be reached: a URL, a protocol binding, and the version it speaks there.
nonisolated struct A2AAgentInterface: Decodable, Equatable, Sendable {
    nonisolated enum CodingKeys: String, CodingKey {
        case url
        case protocolBinding
        case tenant
        case protocolVersion
    }

    let url: String
    /// The specification's core names are `JSONRPC`, `GRPC` and `HTTP+JSON`; it is an open form.
    let protocolBinding: String
    /// The tenant every request to this interface must name; empty when it declares none.
    let tenant: String
    let protocolVersion: String

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        protocolBinding = try container.decode(String.self, forKey: .protocolBinding)
        tenant = try container.decodeIfPresent(String.self, forKey: .tenant) ?? ""
        protocolVersion = try container.decode(String.self, forKey: .protocolVersion)
    }
}

// MARK: - A2AAgentCapabilities

nonisolated struct A2AAgentCapabilities: Decodable, Equatable, Sendable {
    /// Whether the agent takes `SendStreamingMessage` and `SubscribeToTask`. Absent means false.
    let streaming: Bool
    let pushNotifications: Bool
    let extendedAgentCard: Bool
    /// The URIs of the extensions the agent supports, each with whether it insists on them.
    let extensions: [A2AAgentExtension]

    private enum CodingKeys: String, CodingKey {
        case streaming
        case pushNotifications
        case extendedAgentCard
        case extensions
    }

    init(
        streaming: Bool,
        pushNotifications: Bool = false,
        extendedAgentCard: Bool = false,
        extensions: [A2AAgentExtension] = []
    ) {
        self.streaming = streaming
        self.pushNotifications = pushNotifications
        self.extendedAgentCard = extendedAgentCard
        self.extensions = extensions
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        streaming = try container.decodeIfPresent(Bool.self, forKey: .streaming) ?? false
        pushNotifications = try container.decodeIfPresent(Bool.self, forKey: .pushNotifications) ?? false
        extendedAgentCard = try container.decodeIfPresent(Bool.self, forKey: .extendedAgentCard) ?? false
        extensions = try container.decodeIfPresent([A2AAgentExtension].self, forKey: .extensions) ?? []
    }
}

// MARK: - A2AAgentExtension

nonisolated struct A2AAgentExtension: Decodable, Equatable, Sendable {
    let uri: String
    let description: String
    /// Whether the agent insists that a client declare the extension.
    let isRequired: Bool

    private enum CodingKeys: String, CodingKey {
        case uri
        case description
        case required
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        uri = try container.decode(String.self, forKey: .uri)
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        isRequired = try container.decodeIfPresent(Bool.self, forKey: .required) ?? false
    }

    init(uri: String, description: String, isRequired: Bool) {
        self.uri = uri
        self.description = description
        self.isRequired = isRequired
    }
}

// MARK: - A2ASecurityScheme

/// One way an agent accepts credentials, as its card names it. Jackfield reads the schemes to
/// know what a sign-in would need; it holds no credential in this client.
nonisolated enum A2ASecurityScheme: Decodable, Equatable, Sendable {
    case apiKey(description: String, location: String, name: String)
    case http(description: String, scheme: String, bearerFormat: String)
    case oauth2(description: String, metadataURL: String)
    case openIDConnect(description: String, openIDConnectURL: String)
    case mutualTLS(description: String)

    private enum CodingKeys: String, CodingKey {
        case apiKeySecurityScheme
        case httpAuthSecurityScheme
        case oauth2SecurityScheme
        case openIdConnectSecurityScheme
        case mtlsSecurityScheme
    }

    private enum FieldKeys: String, CodingKey {
        case description
        case location
        case name
        case scheme
        case bearerFormat
        case oauth2MetadataUrl
        case openIdConnectUrl
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let kind = container.allKeys.first else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unknown security scheme")
            )
        }
        // The specification flattens each scheme's fields under the scheme's own name.
        let fields = try container.nestedContainer(keyedBy: FieldKeys.self, forKey: kind)
        func text(_ key: FieldKeys) throws -> String {
            try fields.decodeIfPresent(String.self, forKey: key) ?? ""
        }
        switch kind {
        case .apiKeySecurityScheme:
            self = .apiKey(
                description: try text(.description),
                location: try fields.decode(String.self, forKey: .location),
                name: try fields.decode(String.self, forKey: .name)
            )
        case .httpAuthSecurityScheme:
            self = .http(
                description: try text(.description),
                scheme: try fields.decode(String.self, forKey: .scheme),
                bearerFormat: try text(.bearerFormat)
            )
        case .oauth2SecurityScheme:
            self = .oauth2(description: try text(.description), metadataURL: try text(.oauth2MetadataUrl))
        case .openIdConnectSecurityScheme:
            self = .openIDConnect(
                description: try text(.description),
                openIDConnectURL: try fields.decode(String.self, forKey: .openIdConnectUrl)
            )
        case .mtlsSecurityScheme:
            self = .mutualTLS(description: try text(.description))
        }
    }
}

// MARK: - A2ASecurityRequirementEntry

/// One scheme a security requirement names, together with the scopes it asks for.
nonisolated struct A2ASecurityRequirementEntry: Equatable, Sendable {
    let scheme: String
    let scopes: [String]
}

// MARK: - A2ASecurityRequirement

/// One entry of a card's `security` list. The list holds alternatives: the client satisfies the
/// first one it can. An entry with no keys at all (`{}`) names none, which allows anonymous
/// access. The decoder does not promise the card's key order, so an entry whose keys' order the
/// client relies on should carry one key.
nonisolated struct A2ASecurityRequirement: Decodable, Equatable, Sendable {
    /// One entry per key the requirement object carries.
    let entries: [A2ASecurityRequirementEntry]

    init(entries: [A2ASecurityRequirementEntry]) {
        self.entries = entries
    }

    init(scheme: String, scopes: [String]) {
        self.entries = [A2ASecurityRequirementEntry(scheme: scheme, scopes: scopes)]
    }

    /// A requirement is an object whose keys are scheme names and whose values are their scopes.
    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
            intValue = nil
        }

        init?(intValue: Int) {
            nil
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        var entries: [A2ASecurityRequirementEntry] = []
        for key in container.allKeys {
            entries.append(
                A2ASecurityRequirementEntry(
                    scheme: key.stringValue,
                    scopes: try container.decode([String].self, forKey: key)
                )
            )
        }
        self.entries = entries
    }
}

// MARK: - A2AAgentSkill

nonisolated struct A2AAgentSkill: Decodable, Equatable, Sendable {
    let id: String
    let name: String
    let description: String
    let tags: [String]
}

// MARK: - A2AAgentCard

/// An agent's card: who it is, what it can do, and where and how it is reached
/// (specification 4.4.1). Its JSON is the same whatever binding the agent serves.
nonisolated struct A2AAgentCard: Decodable, Equatable, Sendable {
    nonisolated static let wellKnownPath = "/.well-known/agent-card.json"
    nonisolated static let cardFileName = "agent-card.json"

    let name: String
    let description: String
    /// In the agent's order of preference; the first is the one it prefers.
    let supportedInterfaces: [A2AAgentInterface]
    let version: String
    let capabilities: A2AAgentCapabilities
    /// By the name the card's security requirements refer to.
    let securitySchemes: [String: A2ASecurityScheme]
    let securityRequirements: [A2ASecurityRequirement]
    let defaultInputModes: [String]
    let defaultOutputModes: [String]
    let skills: [A2AAgentSkill]
    let iconURL: URL?
    let documentationURL: URL?

    private enum CodingKeys: String, CodingKey {
        case name
        case description
        case supportedInterfaces
        case version
        case capabilities
        case securitySchemes
        case securityRequirements
        case security
        case defaultInputModes
        case defaultOutputModes
        case skills
        case iconUrl
        case documentationUrl
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decode(String.self, forKey: .description)
        let interfaces = try container.decodeIfPresent([A2AAgentInterface].self, forKey: .supportedInterfaces)
        supportedInterfaces = interfaces ?? []
        version = try container.decodeIfPresent(String.self, forKey: .version) ?? ""
        capabilities = try container.decodeIfPresent(A2AAgentCapabilities.self, forKey: .capabilities)
            ?? A2AAgentCapabilities(streaming: false)
        let schemes = try container.decodeIfPresent([String: A2ASecurityScheme].self, forKey: .securitySchemes)
        securitySchemes = schemes ?? [:]
        // The specification's field table names `securityRequirements`; its own sample card and
        // the reference SDKs write `security`. Both are read.
        let requirements = try container.decodeIfPresent([A2ASecurityRequirement].self, forKey: .securityRequirements)
        let legacyRequirements = try container.decodeIfPresent([A2ASecurityRequirement].self, forKey: .security)
        securityRequirements = requirements ?? legacyRequirements ?? []
        defaultInputModes = try container.decodeIfPresent([String].self, forKey: .defaultInputModes) ?? []
        defaultOutputModes = try container.decodeIfPresent([String].self, forKey: .defaultOutputModes) ?? []
        skills = try container.decodeIfPresent([A2AAgentSkill].self, forKey: .skills) ?? []
        iconURL = try container.decodeIfPresent(String.self, forKey: .iconUrl).flatMap(URL.init(string:))
        documentationURL = try container.decodeIfPresent(String.self, forKey: .documentationUrl)
            .flatMap(URL.init(string:))
    }

    /// Reads a card out of the body it was fetched as.
    static func decode(_ data: Data) throws -> A2AAgentCard {
        try JSONDecoder().decode(A2AAgentCard.self, from: data)
    }

    // MARK: - Interface selection

    /// The interface this client uses (specification 8.3.2): the first entry in the card's order
    /// whose binding is one the client implements and whose protocol version is one it speaks.
    /// - returns: `nil` when the card names none, which leaves the agent out of reach.
    func interface(supportedBy bindings: [A2ABinding] = [A2ABinding.jsonRPC]) -> A2AAgentInterface? {
        supportedInterfaces.first { entry in
            bindings.contains { $0.accepts(entry) }
        }
    }
}

// MARK: - A2ABinding

/// A protocol binding this client implements, and the versions it speaks on it.
nonisolated struct A2ABinding: Equatable, Sendable {
    /// JSON-RPC 2.0 over HTTPS, with Server-Sent Events for streams (specification section 9).
    nonisolated static let jsonRPC = A2ABinding(name: "JSONRPC", versions: ["1.0"])

    /// The name the card's `protocolBinding` field carries, compared without case.
    let name: String
    /// The `Major.Minor` versions the client speaks on this binding.
    let versions: [String]

    func accepts(_ entry: A2AAgentInterface) -> Bool {
        entry.protocolBinding.caseInsensitiveCompare(name) == .orderedSame && versions.contains(entry.protocolVersion)
    }
}

// MARK: - A2AServerAddress

/// Where an agent's card is read from.
nonisolated enum A2AServerAddress {
    /// The card URL for what the user gave: a card URL as it is, and a server's address as the
    /// well-known card at that server's root (specification 8.2).
    /// - throws: `A2AError.invalidURL` for an empty address, another scheme than `http` or
    ///   `https`, no host, or a user name or password.
    static func cardURL(from address: String) throws -> URL {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              components.user == nil,
              components.password == nil,
              let url = components.url
        else {
            throw A2AError.invalidURL
        }
        let lastComponent = components.path.split(separator: "/").last.map(String.init) ?? ""
        let isCardURL = lastComponent.lowercased() == A2AAgentCard.cardFileName
        guard !isCardURL else { return url }
        var card = components
        card.path = A2AAgentCard.wellKnownPath
        card.query = nil
        card.fragment = nil
        guard let cardURL = card.url else { throw A2AError.invalidURL }
        return cardURL
    }
}

// MARK: - A2AAgentEndpoint

/// Where a repository reaches one agent: the interface chosen from its card, its tenant, and
/// whether the agent streams.
nonisolated struct A2AAgentEndpoint: Equatable, Sendable {
    /// The interface's URL, exactly as the card declares it.
    let url: URL
    /// Empty when the interface declares none.
    let tenant: String
    /// The card's `capabilities.streaming`, false when absent.
    let supportsStreaming: Bool

    /// Chooses the interface by specification 8.3.2: the first in the card's order whose binding
    /// this client implements, at the URL that interface declares.
    /// - throws: `A2AError.unsupportedInterface` when the card names none, and
    ///   `A2AError.invalidURL` when the chosen interface's URL cannot be used.
    static func select(from card: A2AAgentCard, bindings: [A2ABinding] = [.jsonRPC]) throws -> A2AAgentEndpoint {
        guard let entry = card.interface(supportedBy: bindings) else { throw A2AError.unsupportedInterface }
        guard let url = URL(string: entry.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty
        else {
            throw A2AError.invalidURL
        }
        return A2AAgentEndpoint(
            url: url,
            tenant: entry.tenant,
            supportsStreaming: card.capabilities.streaming
        )
    }
}

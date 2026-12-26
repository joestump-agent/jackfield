//
//  A2AAgentCatalog.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AAgentCatalogEntry

nonisolated struct A2AAgentCatalogEntry: Identifiable, Equatable, Sendable {
    let id: String
    let record: A2AAgentRecord

    var title: String { record.name }
    var subtitle: String { record.description }
}

// MARK: - A2AAgentDraft

nonisolated struct A2AAgentDraft: Equatable, Sendable {
    let cardURL: URL
    let endpoint: A2AAgentEndpoint
    let name: String
    let description: String
    let skills: [A2AAgentSkillRecord]
    let authentication: A2AAgentAuthentication
    let headerName: String?
    let securitySchemeName: String?
    let openIDConnectURL: String?
    let scopes: [String]
    let apiKeyLocation: String?

    init(
        cardURL: URL,
        endpoint: A2AAgentEndpoint,
        name: String,
        description: String,
        skills: [A2AAgentSkillRecord],
        authentication: A2AAgentAuthentication,
        headerName: String? = nil,
        securitySchemeName: String? = nil,
        openIDConnectURL: String? = nil,
        scopes: [String] = [],
        apiKeyLocation: String? = nil
    ) {
        self.cardURL = cardURL
        self.endpoint = endpoint
        self.name = name
        self.description = description
        self.skills = skills
        self.authentication = authentication
        self.headerName = headerName
        self.securitySchemeName = securitySchemeName
        self.openIDConnectURL = openIDConnectURL
        self.scopes = scopes
        self.apiKeyLocation = apiKeyLocation
    }

    /// The endpoint host the credentials will travel to.
    var endpointHost: String { endpoint.url.host ?? "" }
    /// The host the card was fetched from.
    var cardHost: String { cardURL.host ?? "" }
    /// Whether the endpoint sits on the same host as the card, compared without case.
    var endpointHostMatchesCard: Bool {
        endpointHost.caseInsensitiveCompare(cardHost) == .orderedSame
    }
    /// The host of the OpenID Connect sign-in provider the card names, when it names one.
    var openIDConnectHost: String? {
        guard let openIDConnectURL, let host = URL(string: openIDConnectURL)?.host, !host.isEmpty else {
            return nil
        }
        return host
    }

    var credentialIdentity: A2ACredentialIdentity? {
        A2ACredentialIdentity.make(
            endpointURL: endpoint.url.absoluteString,
            authentication: authentication,
            headerName: headerName,
            securitySchemeName: securitySchemeName,
            cardOpenIDConnectURL: openIDConnectURL,
            apiKeyLocation: apiKeyLocation,
            scopes: scopes
        )
    }

    var credentialKey: String? { credentialIdentity?.storageKey }
}

// MARK: - A2AAgentCatalogError

nonisolated enum A2AAgentCatalogError: Error, Equatable {
    case fetchFailed(String)
}

// MARK: - ResolvedSecurity

/// The security a card's requirement list resolves to, ready to be written into a draft. The
/// defaults describe a card with no security requirements: anonymous access.
nonisolated struct ResolvedSecurity: Equatable, Sendable {
    var authentication: A2AAgentAuthentication = .none
    var headerName: String?
    var schemeName: String?
    var openIDConnectURL: String?
    var scopes: [String] = []
    var apiKeyLocation: String?
}

// MARK: - A2AAgentCatalog

@MainActor
final class A2AAgentCatalog {
    private let settingsManager: SettingsManagerProtocol
    private let store: A2AAgentStoreProtocol
    private let fetchCard: @Sendable (URL) async throws -> A2AAgentCard

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        store: A2AAgentStoreProtocol = A2AAgentStore.shared,
        fetchCard: (@Sendable (URL) async throws -> A2AAgentCard)? = nil
    ) {
        self.settingsManager = settingsManager
        self.store = store
        self.fetchCard = fetchCard ?? { url in
            let client = A2AAPIClient(endpoint: url.deletingLastPathComponent())
            return try await client.agentCard(at: url)
        }
    }

    func agents() -> [A2AAgentCatalogEntry] {
        store.listAgents().map { A2AAgentCatalogEntry(id: $0.id, record: $0) }
            .sorted { $0.record.name.localizedCaseInsensitiveCompare($1.record.name) == .orderedAscending }
    }

    func prepareAgent(urlString: String) async throws -> A2AAgentDraft {
        let cardURL = try A2AServerAddress.cardURL(from: urlString)
        let card: A2AAgentCard
        do {
            card = try await fetchCard(cardURL)
        } catch let error as A2AError {
            throw A2AAgentCatalogError.fetchFailed(error.localizedDescription)
        } catch {
            throw A2AAgentCatalogError.fetchFailed(A2AError.transportFailure.localizedDescription)
        }
        let endpoint: A2AAgentEndpoint
        do {
            endpoint = try A2AAgentEndpoint.select(from: card)
        } catch let error as A2AError {
            throw A2AAgentCatalogError.fetchFailed(error.localizedDescription)
        } catch {
            throw A2AAgentCatalogError.fetchFailed(A2AError.invalidResponse.localizedDescription)
        }
        let draft = try makeDraft(cardURL: cardURL, card: card, endpoint: endpoint)
        return draft
    }

    func save(_ draft: A2AAgentDraft) -> A2AAgentRecord {
        let record = A2AAgentRecord(
            cardURL: draft.cardURL.absoluteString,
            endpointURL: draft.endpoint.url.absoluteString,
            tenant: draft.endpoint.tenant,
            name: draft.name,
            description: draft.description,
            skills: draft.skills,
            authentication: draft.authentication,
            headerName: draft.headerName,
            securitySchemeName: draft.securitySchemeName,
            cardOpenIDConnectURL: draft.openIDConnectURL,
            supportsStreaming: draft.endpoint.supportsStreaming,
            scopes: draft.scopes,
            apiKeyLocation: draft.apiKeyLocation
        )
        return store.save(record)
    }

    func delete(agentID: String) {
        store.delete(agentID: agentID)
    }

    func hasValidCredential(for record: A2AAgentRecord) -> Bool {
        store.hasValidCredential(for: record)
    }

    func existingSignIn(for draft: A2AAgentDraft) -> [A2AAgentRecord] {
        guard let identity = draft.credentialIdentity else { return [] }
        return store.listAgents().filter {
            $0.credentialIdentity == identity && store.hasValidCredential(for: $0)
        }
    }

    private func makeDraft(cardURL: URL, card: A2AAgentCard, endpoint: A2AAgentEndpoint) throws -> A2AAgentDraft {
        let security = try chosenSecurity(from: card)
        // An agent that sends credentials over plain http puts them on the wire in clear text, so
        // a credential-bearing agent must be reached over https.
        if endpoint.url.scheme?.lowercased() == "http", security.authentication != .none {
            throw A2AAgentCatalogError.fetchFailed(String(localized: """
                This agent sends credentials over plain http, which Jackfield refuses. Use an https address.
                """))
        }
        return A2AAgentDraft(
            cardURL: cardURL,
            endpoint: endpoint,
            name: card.name,
            description: card.description,
            skills: card.skills.map {
                A2AAgentSkillRecord(id: $0.id, name: $0.name, description: $0.description, tags: $0.tags)
            },
            authentication: security.authentication,
            headerName: security.headerName,
            securitySchemeName: security.schemeName,
            openIDConnectURL: security.openIDConnectURL,
            scopes: security.scopes,
            apiKeyLocation: security.apiKeyLocation
        )
    }

    /// The security a card's requirement list resolves to. The list holds alternatives and the
    /// client satisfies the first one it can; a requirement with no keys at all (`{}`) names no
    /// schemes, which allows anonymous access. Every scheme a chosen requirement names must be
    /// declared by the card, and a requirement that names several schemes at once is refused:
    /// the agent record carries one credential. The decoder does not promise the card's key
    /// order, so a requirement that relies on entry order should name one scheme.
    private func chosenSecurity(from card: A2AAgentCard) throws -> ResolvedSecurity {
        guard let requirement = card.securityRequirements.first(where: { !$0.entries.isEmpty }) else {
            return ResolvedSecurity()
        }
        for entry in requirement.entries where card.securitySchemes[entry.scheme] == nil {
            throw A2AAgentCatalogError.fetchFailed(
                String(localized: "The agent's card names a security scheme it does not declare.")
            )
        }
        guard requirement.entries.count == 1 else {
            throw A2AAgentCatalogError.fetchFailed(
                String(
                    localized: "This agent asks for several sign-in schemes at once, which Jackfield does not support."
                )
            )
        }
        let entry = requirement.entries[0]
        guard let scheme = card.securitySchemes[entry.scheme] else { return ResolvedSecurity() }
        switch scheme {
        case .apiKey(_, let location, let name):
            return ResolvedSecurity(
                authentication: .apiKey, headerName: name, schemeName: entry.scheme,
                openIDConnectURL: nil, scopes: entry.scopes, apiKeyLocation: location
            )
        case .http(_, let httpScheme, _):
            guard httpScheme.caseInsensitiveCompare("bearer") == .orderedSame else {
                throw A2AAgentCatalogError.fetchFailed(
                    String(localized: "This agent asks for a sign-in method Jackfield does not support.")
                )
            }
            return ResolvedSecurity(
                authentication: .bearerToken, headerName: nil, schemeName: entry.scheme,
                openIDConnectURL: nil, scopes: entry.scopes, apiKeyLocation: nil
            )
        case .openIDConnect(_, let openIDConnect):
            return ResolvedSecurity(
                authentication: .openIDConnect, headerName: nil, schemeName: entry.scheme,
                openIDConnectURL: openIDConnect, scopes: entry.scopes, apiKeyLocation: nil
            )
        case .oauth2, .mutualTLS:
            throw A2AAgentCatalogError.fetchFailed(
                String(localized: "This agent asks for a sign-in method Jackfield does not support.")
            )
        }
    }
}

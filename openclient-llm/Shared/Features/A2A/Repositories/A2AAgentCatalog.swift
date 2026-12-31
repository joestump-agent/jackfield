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
    let canDeclareSignIn: Bool
    var hostSignIn: A2AHostSignIn?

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
        apiKeyLocation: String? = nil,
        canDeclareSignIn: Bool = true,
        hostSignIn: A2AHostSignIn? = nil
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
        self.canDeclareSignIn = canDeclareSignIn
        self.hostSignIn = hostSignIn
    }

    /// Which token the saved agent is sent. Only a host sign-in chooses; a sign-in the card itself
    /// declares sends the access token.
    var signInToken: A2ASignInToken { hostSignIn?.token ?? .accessToken }
    var endpointOrigin: String { A2AAgentOrigin.originString(from: endpoint.url) }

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

extension A2AAgentDraft {
    func declaringOpenIDConnect(issuer: String, token: A2ASignInToken = .accessToken) throws -> A2AAgentDraft {
        guard canDeclareSignIn else {
            throw A2AAgentCatalogError.fetchFailed(
                String(localized: "This agent's card explicitly allows anonymous access.")
            )
        }
        guard authentication == .none else {
            throw A2AAgentCatalogError.fetchFailed(
                String(localized: "This agent's card already says how to sign in.")
            )
        }
        guard endpoint.url.scheme?.lowercased() == "https" else {
            throw A2AAgentCatalogError.fetchFailed(String(localized: """
                This agent sends credentials over plain http, which Jackfield refuses. Use an https address.
                """))
        }
        let normalized = try normalizedIssuer(from: issuer)
        let signIn = A2AHostSignIn(origin: endpointOrigin, issuer: normalized, token: token)
        return A2AAgentDraft(
            cardURL: cardURL,
            endpoint: endpoint,
            name: name,
            description: description,
            skills: skills,
            authentication: .openIDConnect,
            headerName: headerName,
            securitySchemeName: securitySchemeName,
            openIDConnectURL: signIn.openIDConnectURL,
            scopes: scopes,
            apiKeyLocation: apiKeyLocation,
            canDeclareSignIn: canDeclareSignIn,
            hostSignIn: signIn
        )
    }

    private func normalizedIssuer(from issuer: String) throws -> String {
        let trimmed = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              let issuerURL = components.url,
              A2AOIDCDiscovery.isSecureTransport(issuerURL) else {
            throw A2AAgentCatalogError.fetchFailed(
                String(localized: "Enter a valid OpenID Connect issuer URL.")
            )
        }
        var normalized = components
        normalized.scheme = scheme
        normalized.host = host.lowercased()
        var path = normalized.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        normalized.percentEncodedPath = path
        guard let normalizedURL = normalized.url else {
            throw A2AAgentCatalogError.fetchFailed(
                String(localized: "Enter a valid OpenID Connect issuer URL.")
            )
        }
        return normalizedURL.absoluteString
    }

    func applyingHostSignIn(_ signIn: A2AHostSignIn) -> A2AAgentDraft? {
        guard signIn.origin == endpointOrigin else { return nil }
        return try? declaringOpenIDConnect(issuer: signIn.issuer, token: signIn.token)
    }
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

    /// The saved agent's card as its server serves it now, for the agent's details page.
    func currentCard(for record: A2AAgentRecord) async throws -> A2AAgentCard {
        guard let url = URL(string: record.cardURL) else { throw A2AError.invalidURL }
        return try await currentCard(at: url)
    }

    func currentCard(at url: URL) async throws -> A2AAgentCard {
        try await fetchCard(url)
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
        if draft.canDeclareSignIn, draft.authentication == .none,
           let signIn = hostSignIn(for: draft) {
            return draft.applyingHostSignIn(signIn) ?? draft
        }
        return draft
    }

    func save(_ draft: A2AAgentDraft) async -> A2AAgentRecord {
        if let signIn = draft.hostSignIn,
           draft.authentication == .openIDConnect,
           signIn.origin == draft.endpointOrigin {
            let others = settingsManager.getA2AHostSignIns().filter { $0.origin != signIn.origin }
            settingsManager.setA2AHostSignIns(others + [signIn])
        }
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
            apiKeyLocation: draft.apiKeyLocation,
            signInToken: draft.signInToken
        )
        return await store.save(record)
    }

    @discardableResult
    func delete(agentID: String) async -> Bool {
        await store.delete(agentID: agentID)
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
            apiKeyLocation: security.apiKeyLocation,
            canDeclareSignIn: card.securityRequirements.isEmpty && card.securitySchemes.isEmpty
        )
    }

    private func hostSignIn(for draft: A2AAgentDraft) -> A2AHostSignIn? {
        if let saved = settingsManager.getA2AHostSignIns().first(where: { $0.origin == draft.endpointOrigin }) {
            return saved
        }
        let suffix = "/.well-known/openid-configuration"
        return store.listAgents()
            .filter { $0.authentication == .openIDConnect }
            .filter { agent in
                URL(string: agent.endpointURL).map(A2AAgentOrigin.originString(from:)) == draft.endpointOrigin
            }
            .compactMap { agent in
                guard let discoveryURL = agent.cardOpenIDConnectURL, discoveryURL.hasSuffix(suffix) else {
                    return nil
                }
                return A2AHostSignIn(
                    origin: draft.endpointOrigin,
                    issuer: String(discoveryURL.dropLast(suffix.count)),
                    token: agent.signInToken
                )
            }
            .first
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

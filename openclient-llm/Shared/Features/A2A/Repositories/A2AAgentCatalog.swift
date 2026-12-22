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
}

// MARK: - A2AAgentCatalogError

nonisolated enum A2AAgentCatalogError: Error, Equatable {
    case fetchFailed(String)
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
            supportsStreaming: draft.endpoint.supportsStreaming
        )
        store.save(record)
        return record
    }

    func delete(agentID: String) {
        store.delete(agentID: agentID)
    }

    private func makeDraft(cardURL: URL, card: A2AAgentCard, endpoint: A2AAgentEndpoint) throws -> A2AAgentDraft {
        let requirement = card.securityRequirements.first
        let authentication: A2AAgentAuthentication
        let headerName: String?
        let schemeName = requirement?.scheme
        let openIDConnectURL: String?
        if let requirement,
           let scheme = card.securitySchemes[requirement.scheme] {
            switch scheme {
            case .apiKey(_, _, let name):
                authentication = .apiKey
                headerName = name
                openIDConnectURL = nil
            case .http(_, let scheme, _):
                guard scheme.caseInsensitiveCompare("bearer") == .orderedSame else {
                    throw A2AAgentCatalogError.fetchFailed(A2AError.invalidResponse.localizedDescription)
                }
                authentication = .bearerToken
                headerName = nil
                openIDConnectURL = nil
            case .openIDConnect(_, let openIDConnect):
                authentication = .openIDConnect
                headerName = nil
                openIDConnectURL = openIDConnect
            default:
                throw A2AAgentCatalogError.fetchFailed(String(localized: "This agent asks for a sign-in method Jackfield does not support."))
            }
        } else {
            authentication = .none
            headerName = nil
            openIDConnectURL = nil
        }
        return A2AAgentDraft(
            cardURL: cardURL,
            endpoint: endpoint,
            name: card.name,
            description: card.description,
            skills: card.skills.map { A2AAgentSkillRecord(id: $0.id, name: $0.name, description: $0.description, tags: $0.tags) },
            authentication: authentication,
            headerName: headerName,
            securitySchemeName: schemeName,
            openIDConnectURL: openIDConnectURL
        )
    }
}

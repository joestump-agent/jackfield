//
//  A2AAgentCatalogTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AAgentCatalogTests: XCTestCase {
    func test_prepareAgent_serverURLFetchesCardAndBuildsPreview() async throws {
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(A2AFixtures.specificationCard.utf8)) }
        )

        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        XCTAssertEqual(draft.name, "GeoSpatial Route Planner Agent")
        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertFalse(draft.skills.isEmpty)
    }

    func test_prepareAgent_openIDConnectSchemeRequiresOIDC() async throws {
        let card = #"""
        {
          "name": "OIDC",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "oidc": {
              "openIdConnectSecurityScheme": {
                "openIdConnectUrl": "https://issuer.example.com/.well-known/openid-configuration"
              }
            }
          },
          "security": [{"oidc": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertEqual(draft.openIDConnectURL, "https://issuer.example.com/.well-known/openid-configuration")
    }

    func test_prepareAgent_unsupportedSchemeIsRefusedWithReason() async {
        let card = #"""
        {
          "name": "OAuth2",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "oauth": {
              "oauth2SecurityScheme": {
                "oauth2MetadataUrl": "https://issuer.example.com"
              }
            }
          },
          "security": [{"oauth": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        do {
            _ = try await catalog.prepareAgent(urlString: "https://agent.example.com")
            XCTFail("Expected refusal")
        } catch let error as A2AAgentCatalogError {
            guard case .fetchFailed(let message) = error else {
                XCTFail("Wrong error")
                return
            }
            XCTAssertFalse(message.isEmpty)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func test_save_persistsAgent() {
        let store = StubA2AAgentStore()
        let catalog = A2AAgentCatalog(settingsManager: MockSettingsManager(), store: store, fetchCard: { _ in fatalError() })
        let draft = A2AAgentDraft(
            cardURL: URL(string: "https://agent.example.com/.well-known/agent-card.json")!,
            endpoint: A2AAgentEndpoint(url: URL(string: "https://agent.example.com/rpc")!, tenant: "", supportsStreaming: true),
            name: "Agent",
            description: "Desc",
            skills: [],
            authentication: .bearerToken,
            headerName: nil,
            securitySchemeName: "bearer",
            openIDConnectURL: nil
        )

        let saved = catalog.save(draft)

        XCTAssertEqual(store.agents.first?.id, saved.id)
        XCTAssertEqual(store.agents.first?.authentication, .bearerToken)
    }

    func test_save_keepsTheCardsStreamingCapability() {
        let store = StubA2AAgentStore()
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(), store: store, fetchCard: { _ in fatalError() }
        )
        let endpointURL = URL(string: "https://agent.example.com/rpc") ?? URL(fileURLWithPath: "/")
        let draft = A2AAgentDraft(
            cardURL: URL(string: "https://agent.example.com/.well-known/agent-card.json") ?? URL(fileURLWithPath: "/"),
            endpoint: A2AAgentEndpoint(url: endpointURL, tenant: "", supportsStreaming: false),
            name: "Polled agent",
            description: "",
            skills: [],
            authentication: .none,
            headerName: nil,
            securitySchemeName: nil,
            openIDConnectURL: nil
        )

        let saved = catalog.save(draft)

        XCTAssertFalse(saved.supportsStreaming)
        XCTAssertEqual(store.agents.first?.supportsStreaming, false)
    }

    func test_record_savedBeforeTheCapabilityWasKept_decodesAsStreaming() throws {
        let legacy = #"""
        {"id": "agent-1", "cardURL": "https://agent.example.com/.well-known/agent-card.json",
         "endpointURL": "https://agent.example.com/rpc", "tenant": "", "name": "Agent",
         "description": "", "skills": [], "authentication": "none"}
        """#

        let record = try JSONDecoder().decode(A2AAgentRecord.self, from: Data(legacy.utf8))

        XCTAssertTrue(record.supportsStreaming)
        let roundTripped = A2AAgentRecord(
            id: record.id, cardURL: record.cardURL, endpointURL: record.endpointURL, tenant: "", name: record.name,
            description: "", skills: [], authentication: .none, supportsStreaming: false
        )
        let decoded = try JSONDecoder().decode(A2AAgentRecord.self, from: JSONEncoder().encode(roundTripped))
        XCTAssertEqual(decoded, roundTripped)
    }

    func test_storeRepository_agentThatDoesNotStream_pollsItsTurns() async throws {
        let transport = MockA2ATransport(baseURL: URL(string: "https://agent.example.com") ?? URL(fileURLWithPath: "/"))
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(A2AFixtures.messageResult)))
        let store = A2AAgentStore(
            settingsManager: MockSettingsManager(),
            keychainManager: MockKeychainManager(),
            transportFactory: { transport }
        )
        let agent = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Polled agent",
            description: "",
            skills: [],
            authentication: .none,
            supportsStreaming: false
        )

        let stream = try await store.repository(for: agent).startTurn(A2AClientRepositoryTests.request)
        _ = await A2AClientRepositoryTests.collect(stream)

        XCTAssertEqual(transport.requests(for: "SendMessage").count, 1)
        XCTAssertTrue(transport.requests(for: "SendStreamingMessage").isEmpty)
    }
}

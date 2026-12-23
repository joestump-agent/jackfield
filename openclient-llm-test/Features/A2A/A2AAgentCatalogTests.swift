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

    func test_prepareAgent_credentialAgentOverPlainHTTPIsRefused() async throws {
        // Given: an agent that sends an API key, reached over plain http.
        let card = #"""
        {
          "name": "Plain HTTP",
          "description": "",
          "url": "http://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "http://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "key": {
              "apiKeySecurityScheme": {
                "location": "header",
                "name": "X-Api-Key"
              }
            }
          },
          "security": [{"key": ["read"]}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When / Then: plain http would put the key on the wire in clear text.
        do {
            _ = try await catalog.prepareAgent(urlString: "http://agent.example.com")
            XCTFail("Expected a refusal")
        } catch let error as A2AAgentCatalogError {
            guard case .fetchFailed(let message) = error else {
                XCTFail("Wrong error")
                return
            }
            XCTAssertTrue(message.contains("plain http"), "Unexpected message: \(message)")
        }
    }

    func test_prepareAgent_anonymousAgentOverPlainHTTPIsAccepted() async throws {
        // Given: an agent that sends no credential, reached over plain http.
        let card = #"""
        {
          "name": "Open",
          "description": "",
          "url": "http://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "http://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "security": [{}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "http://agent.example.com")

        // Then
        XCTAssertEqual(draft.authentication, .none)
        XCTAssertEqual(draft.endpoint.url.scheme, "http")
    }

    func test_prepareAgent_requirementNamingAnUndeclaredSchemeIsRefused() async throws {
        // Given: a requirement that names a scheme the card does not declare among its schemes.
        let card = #"""
        {
          "name": "Undeclared",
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
          "security": [{"missing": []}, {"oidc": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When / Then: the requirement is refused instead of silently falling back to anonymous.
        do {
            _ = try await catalog.prepareAgent(urlString: "https://agent.example.com")
            XCTFail("Expected a refusal")
        } catch let error as A2AAgentCatalogError {
            guard case .fetchFailed(let message) = error else {
                XCTFail("Wrong error")
                return
            }
            XCTAssertFalse(message.isEmpty)
        }
    }

    func test_prepareAgent_alternativesPastAnEmptyRequirementAreRead() async throws {
        // Given: a requirement list whose first entry is empty and whose second names OIDC.
        let card = #"""
        {
          "name": "Alternatives",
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
          "security": [{}, {"oidc": ["openid", "profile"]}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        // Then: the alternative past the empty entry is the one satisfied.
        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertEqual(draft.openIDConnectURL, "https://issuer.example.com/.well-known/openid-configuration")
        XCTAssertEqual(draft.scopes, ["openid", "profile"])
    }

    func test_prepareAgent_requirementWithSeveralSchemesIsRefused() async throws {
        // Given: one requirement that names an API key and bearer together.
        let card = #"""
        {
          "name": "Several schemes",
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
            "key": {
              "apiKeySecurityScheme": {
                "location": "query",
                "name": "key"
              }
            },
            "bearer": {
              "httpAuthSecurityScheme": {
                "scheme": "bearer"
              }
            }
          },
          "security": [{"key": ["read"], "bearer": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When / Then: the agent record carries one credential, so the pair is refused clearly.
        do {
            _ = try await catalog.prepareAgent(urlString: "https://agent.example.com")
            XCTFail("Expected a refusal")
        } catch let error as A2AAgentCatalogError {
            guard case .fetchFailed(let message) = error else {
                XCTFail("Wrong error")
                return
            }
            XCTAssertFalse(message.isEmpty)
        }
    }

    func test_prepareAgent_apiKeySchemeCarriesItsLocationAndScopes() async throws {
        // Given: a card whose requirement names an API key that travels as a query item.
        let card = #"""
        {
          "name": "Keyed",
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
            "key": {
              "apiKeySecurityScheme": {
                "location": "query",
                "name": "key"
              }
            }
          },
          "security": [{"key": ["read", "write"]}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        // Then
        XCTAssertEqual(draft.authentication, .apiKey)
        XCTAssertEqual(draft.headerName, "key")
        XCTAssertEqual(draft.apiKeyLocation, "query")
        XCTAssertEqual(draft.scopes, ["read", "write"])
    }

    func test_prepareAgent_emptyRequirementAllowsAnonymous() async throws {
        // Given: a card whose only requirement is empty, which allows anonymous access.
        let card = #"""
        {
          "name": "Anonymous",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "security": [{}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        // Then
        XCTAssertEqual(draft.authentication, .none)
        XCTAssertNil(draft.headerName)
        XCTAssertNil(draft.openIDConnectURL)
    }
}

// MARK: - A2AAgentCatalogSaveTests

/// Saving a prepared draft and the repository a saved agent gets.
@MainActor
final class A2AAgentCatalogSaveTests: XCTestCase {
    func test_save_persistsAgent() {
        let store = StubA2AAgentStore()
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(), store: store, fetchCard: { _ in fatalError() }
        )
        let draft = A2AAgentDraft(
            cardURL: URL(string: "https://agent.example.com/.well-known/agent-card.json")!,
            endpoint: A2AAgentEndpoint(
                url: URL(string: "https://agent.example.com/rpc")!, tenant: "", supportsStreaming: true
            ),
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

    // MARK: - Card-derived identity

    func test_stableID_theSameCardOnTwoDevices_derivesTheSameAgentID() {
        // Given: the card of one agent, reached the way each of two devices reached it.
        let viaServerAddress = A2AAgentRecord.stableID(
            cardURL: "https://agent.example.com/.well-known/agent-card.json", tenant: ""
        )

        // When: the identity is derived from URL shapes that do not change the agent.
        let withDefaultPort = A2AAgentRecord.stableID(
            cardURL: "https://AGENT.example.com:443/.well-known/agent-card.json", tenant: ""
        )
        let withQueryAndFragment = A2AAgentRecord.stableID(
            cardURL: "https://agent.example.com/.well-known/agent-card.json?x=1#top", tenant: ""
        )
        let withTrailingSlash = A2AAgentRecord.stableID(
            cardURL: "https://agent.example.com/.well-known/agent-card.json/", tenant: ""
        )

        // Then: every device derives the same id, and a different tenant is another identity.
        XCTAssertEqual(withDefaultPort, viaServerAddress)
        XCTAssertEqual(withQueryAndFragment, viaServerAddress)
        XCTAssertEqual(withTrailingSlash, viaServerAddress)
        XCTAssertNotEqual(
            A2AAgentRecord.stableID(cardURL: "https://agent.example.com/.well-known/agent-card.json", tenant: "two"),
            viaServerAddress
        )
    }

    func test_save_theRecordCarriesTheIDItsCardDerives() {
        let store = StubA2AAgentStore()
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(), store: store, fetchCard: { _ in fatalError() }
        )
        let draft = A2AAgentDraft(
            cardURL: URL(string: "https://agent.example.com/.well-known/agent-card.json")!,
            endpoint: A2AAgentEndpoint(
                url: URL(string: "https://agent.example.com/rpc")!, tenant: "tenant-7", supportsStreaming: true
            ),
            name: "Agent",
            description: "",
            skills: [],
            authentication: .none,
            headerName: nil,
            securitySchemeName: nil,
            openIDConnectURL: nil
        )

        let saved = catalog.save(draft)

        XCTAssertEqual(saved.id, A2AAgentRecord.stableID(cardURL: draft.cardURL.absoluteString, tenant: "tenant-7"))
        XCTAssertEqual(saved.derivedID, saved.id)
    }

    func test_listAgents_aLegacyRecordIsReKeyedToTheDerivedIDAndKeepsItsCredential() {
        // Given: a record saved before ids were derived from the card, with its credential under
        // the id the store happened to give it.
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let legacyID = "1E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5B"
        let record = A2AAgentRecord(
            id: legacyID,
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: .bearerToken
        )
        settings.setA2AAgents([record])
        _ = keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "tok", origin: "https://agent.example.com"), agentID: legacyID
        )
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)

        // When
        let agents = store.listAgents()

        // Then: the record carries the derived id, the old id stays findable through it, and the
        // credential moved along. A second read changes nothing.
        let derived = A2AAgentRecord.stableID(cardURL: record.cardURL, tenant: "")
        XCTAssertEqual(agents.count, 1)
        XCTAssertEqual(agents.first?.id, derived)
        XCTAssertEqual(agents.first?.legacyIDs, [legacyID])
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: derived)?.token, "tok")
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: legacyID))
        XCTAssertEqual(store.listAgents(), agents)
    }

    func test_listAgents_twoRecordsOfOneCard_collapseOntoOneRecord() {
        // Given: the same agent added twice, each record under the id its device gave it.
        let settings = MockSettingsManager()
        let first = A2AAgentRecord(
            id: "1E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5B",
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "First save",
            skills: [],
            authentication: .none
        )
        let second = A2AAgentRecord(
            id: "2E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5C",
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "Second save",
            skills: [],
            authentication: .none
        )
        settings.setA2AAgents([first, second])
        let store = A2AAgentStore(settingsManager: settings, keychainManager: MockKeychainManager())

        // When
        let agents = store.listAgents()

        // Then: one record stays, the newest, carrying both ids it carried before.
        XCTAssertEqual(agents.count, 1)
        XCTAssertEqual(agents.first?.description, "Second save")
        XCTAssertEqual(Set(agents.first?.legacyIDs ?? []), [first.id, second.id])
    }

    func test_lookup_aLegacyIDFindsTheRecordThatCarriedIt() {
        let legacyID = "1E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5B"
        let record = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: .none,
            legacyIDs: [legacyID]
        )
        let agents = [record]

        XCTAssertEqual(agents.record(named: record.id)?.id, record.id)
        XCTAssertEqual(agents.record(named: legacyID)?.id, record.id)
        XCTAssertNil(agents.record(named: "3E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5D"))
    }

    func test_delete_aReKeyedRecord_cleansTheIdentityDataOfEveryIDItCarried() {
        // Given: a record saved before ids were derived from the card. The first read re-keys it to
        // the derived id and moves its credential, OIDC sign-in, and OAuth metadata onto that id,
        // keeping the old id as a legacy id.
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let legacyID = "1E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5B"
        let record = A2AAgentRecord(
            id: legacyID,
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://agent.example.com"
        )
        settings.setA2AAgents([record])
        _ = keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "tok", origin: "https://agent.example.com"), agentID: legacyID
        )
        _ = keychain.setA2AAgentOIDCCredentials(
            A2AAgentOIDCCredentials(
                accessToken: "access", refreshToken: "refresh", expirationDate: nil,
                origin: "https://agent.example.com", issuer: "https://agent.example.com"
            ),
            agentID: legacyID
        )
        settings.setA2AAgentOAuthMetadata(
            A2AAgentOAuthMetadata(
                issuer: "https://agent.example.com",
                authorizationEndpoint: "https://agent.example.com/authorize",
                tokenEndpoint: "https://agent.example.com/token",
                revocationEndpoint: nil
            ),
            agentID: legacyID
        )
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let derived = A2AAgentRecord.stableID(cardURL: record.cardURL, tenant: "")
        _ = store.listAgents() // Re-keys the record to the derived id and moves its identity data.

        // When
        store.delete(agentID: derived)

        // Then: the record is gone, and every id it carried has its identity data cleaned up.
        XCTAssertTrue(settings.getA2AAgents().isEmpty)
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: derived))
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: legacyID))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: derived))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: legacyID))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: derived))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: legacyID))
    }
}

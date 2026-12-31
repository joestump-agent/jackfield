//
//  A2AAgentCatalogSaveTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Saving a prepared draft and the repository a saved agent gets.
@MainActor
final class A2AAgentCatalogSaveTests: XCTestCase {
    func test_save_persistsAgent() async {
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

        let saved = await catalog.save(draft)

        XCTAssertEqual(store.agents.first?.id, saved.id)
        XCTAssertEqual(store.agents.first?.authentication, .bearerToken)
    }

    func test_save_keepsTheCardsStreamingCapability() async {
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

        let saved = await catalog.save(draft)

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

    func test_save_theRecordCarriesTheIDItsCardDerives() async {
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

        let saved = await catalog.save(draft)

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
        let credentialKey = agents.first?.credentialKey ?? derived
        XCTAssertEqual(agents.count, 1)
        XCTAssertEqual(agents.first?.id, derived)
        XCTAssertEqual(agents.first?.legacyIDs, [legacyID])
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: credentialKey)?.token, "tok")
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: derived))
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

    func test_lookup_derivedIDFindsTheRecordThatDerivesIt() {
        let record = A2AAgentRecord(
            id: "legacy-record-id",
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: .none
        )
        let agents = [record]

        XCTAssertEqual(agents.record(named: record.derivedID)?.id, record.id)
    }

    func test_delete_aReKeyedRecord_cleansTheIdentityDataOfEveryIDItCarried() async {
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
        let agents = store.listAgents() // Re-keys the record to the derived id and moves its identity data.
        let credentialKey = agents.first?.credentialKey ?? derived

        // When
        await store.delete(agentID: derived)

        // Then: the record is gone, and every id it carried has its identity data cleaned up.
        XCTAssertTrue(settings.getA2AAgents().isEmpty)
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: credentialKey))
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: derived))
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: legacyID))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: derived))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: legacyID))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: credentialKey))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: derived))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: legacyID))
    }

    func test_credentialKey_distinguishesAPIKeyLocations() {
        let header = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc", tenant: "", name: "Agent",
            description: "", skills: [], authentication: .apiKey, headerName: "X-Key",
            securitySchemeName: "key", apiKeyLocation: "header"
        )
        let query = A2AAgentRecord(
            cardURL: header.cardURL, endpointURL: header.endpointURL, tenant: "", name: "Agent",
            description: "", skills: [], authentication: .apiKey, headerName: "X-Key",
            securitySchemeName: "key", apiKeyLocation: "query"
        )

        XCTAssertNotEqual(header.credentialKey, query.credentialKey)
    }

    func test_credentialKey_doesNotConflateEncodedAndLiteralIssuerPaths() {
        let encoded = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc", tenant: "", name: "Agent",
            description: "", skills: [], authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://id.example.com/a%2Fb"
        )
        let literal = A2AAgentRecord(
            cardURL: encoded.cardURL, endpointURL: encoded.endpointURL, tenant: "", name: "Agent",
            description: "", skills: [], authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://id.example.com/a/b"
        )

        XCTAssertNotEqual(encoded.credentialKey, literal.credentialKey)
    }

    func test_lookup_ambiguousLegacyAlias_returnsNil() {
        let first = A2AAgentRecord(
            id: "first", cardURL: "https://one.example.com/.well-known/agent-card.json",
            endpointURL: "https://one.example.com/rpc", tenant: "", name: "One",
            description: "", skills: [], authentication: .none, legacyIDs: ["shared"]
        )
        let second = A2AAgentRecord(
            id: "second", cardURL: "https://two.example.com/.well-known/agent-card.json",
            endpointURL: "https://two.example.com/rpc", tenant: "", name: "Two",
            description: "", skills: [], authentication: .none, legacyIDs: ["shared"]
        )

        XCTAssertNil([first, second].record(named: "shared"))
    }

    func test_existingSignIn_agentAddedAgainOnTheSameScheme_reusesTheSignIn() async throws {
        // Given: a saved agent with a credential, and a second agent with the same credential identity.
        let settings = MockSettingsManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: MockKeychainManager())
        let catalog = A2AAgentCatalog(
            settingsManager: settings, store: store, fetchCard: { _ in fatalError() }
        )
        let saved = await catalog.save(try draft(name: "First"))
        XCTAssertTrue(store.setCredential(for: saved, token: "secret-1"))

        // When
        let existing = catalog.existingSignIn(for: try draft(name: "Second"))

        // Then: the second agent needs no new sign-in.
        XCTAssertEqual(existing.map(\.id), [saved.id])
        let second = await catalog.save(try draft(name: "Second"))
        XCTAssertNotEqual(second.id, saved.id)
        XCTAssertTrue(catalog.hasValidCredential(for: second))
    }

    private func draft(name: String) throws -> A2AAgentDraft {
        let card = try XCTUnwrap(URL(string: "https://agent.example.com/.well-known/\(name.lowercased())-card.json"))
        let endpoint = try XCTUnwrap(URL(string: "https://agent.example.com/\(name.lowercased())/rpc"))
        return A2AAgentDraft(
            cardURL: card,
            endpoint: A2AAgentEndpoint(url: endpoint, tenant: "", supportsStreaming: true),
            name: name,
            description: "",
            skills: [],
            authentication: .bearerToken,
            headerName: nil,
            securitySchemeName: "bearer",
            openIDConnectURL: nil
        )
    }
}

@MainActor
final class A2AHostSignInTests: XCTestCase {
    func test_prepareAgent_missingSecurity_inheritsHostSignInForEndpointOrigin() async throws {
        let settings = MockSettingsManager()
        settings.setA2AHostSignIns([
            A2AHostSignIn(origin: "https://gw.example.com", issuer: "https://id.example.com/realms/home/")
        ])
        let card = gatewayCard
        let catalog = A2AAgentCatalog(
            settingsManager: settings,
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        let draft = try await catalog.prepareAgent(urlString: "https://gw.example.com")

        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertEqual(
            draft.openIDConnectURL,
            "https://id.example.com/realms/home/.well-known/openid-configuration"
        )
        XCTAssertEqual(draft.hostSignIn?.origin, "https://gw.example.com")
    }

    func test_prepareAgent_missingSecurity_doesNotInheritAnotherOrigin() async throws {
        let settings = MockSettingsManager()
        settings.setA2AHostSignIns([
            A2AHostSignIn(origin: "https://other.example.com", issuer: "https://id.example.com")
        ])
        let card = gatewayCard
        let catalog = A2AAgentCatalog(
            settingsManager: settings,
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        let draft = try await catalog.prepareAgent(urlString: "https://gw.example.com")

        XCTAssertEqual(draft.authentication, .none)
        XCTAssertNil(draft.hostSignIn)
    }

    func test_prepareAgent_explicitAnonymousRequirement_doesNotInheritHostSignIn() async throws {
        let settings = MockSettingsManager()
        settings.setA2AHostSignIns([
            A2AHostSignIn(origin: "https://gw.example.com", issuer: "https://id.example.com")
        ])
        let card = gatewayCard.replacingOccurrences(
            of: "\"skills\": []",
            with: "\"skills\": [], \"security\": [{}]"
        )
        let catalog = A2AAgentCatalog(
            settingsManager: settings,
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        let draft = try await catalog.prepareAgent(urlString: "https://gw.example.com")

        XCTAssertEqual(draft.authentication, .none)
        XCTAssertFalse(draft.canDeclareSignIn)
        XCTAssertNil(draft.hostSignIn)
    }

    func test_declaringOpenIDConnect_validatesAndNormalizesIssuer() async throws {
        let card = gatewayCard
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )
        let draft = try await catalog.prepareAgent(urlString: "https://gw.example.com")

        let declared = try draft.declaringOpenIDConnect(issuer: "  HTTPS://ID.EXAMPLE.COM/realms/home/  ")
        XCTAssertEqual(declared.authentication, .openIDConnect)
        XCTAssertEqual(
            declared.openIDConnectURL,
            "https://id.example.com/realms/home/.well-known/openid-configuration"
        )
        for issuer in ["", "id.example.com", "http://id.example.com", "https://user@id.example.com",
                       "https://id.example.com?x=1", "ftp://id.example.com"] {
            XCTAssertThrowsError(try draft.declaringOpenIDConnect(issuer: issuer), "issuer: \(issuer)")
        }
        let loopback = try draft.declaringOpenIDConnect(issuer: "http://localhost:8080")
        XCTAssertEqual(loopback.openIDConnectURL, "http://localhost:8080/.well-known/openid-configuration")
    }

    func test_prepareAgent_missingSecurity_normalizesDefaultPortForHostSignIn() async throws {
        let settings = MockSettingsManager()
        settings.setA2AHostSignIns([
            A2AHostSignIn(origin: "https://gw.example.com", issuer: "https://id.example.com")
        ])
        let card = gatewayCard.replacingOccurrences(
            of: "https://gw.example.com/rpc",
            with: "https://gw.example.com:443/rpc"
        )
        let catalog = A2AAgentCatalog(
            settingsManager: settings,
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        let draft = try await catalog.prepareAgent(urlString: "https://gw.example.com")

        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertEqual(draft.hostSignIn?.origin, "https://gw.example.com")
    }

    func test_deleteAll_removesHostSignIns() {
        let suiteName = "wtf.stump.jackfield.test.a2a-host-sign-in-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create isolated defaults")
            return
        }
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let settings = SettingsManager(defaults: defaults, keychainManager: MockKeychainManager())
        settings.setA2AHostSignIns([
            A2AHostSignIn(origin: "https://gw.example.com", issuer: "https://id.example.com")
        ])

        settings.deleteAll()

        XCTAssertTrue(settings.getA2AHostSignIns().isEmpty)
    }

    private var gatewayCard: String {
        #"""
        {
          "name": "Gateway agent",
          "description": "",
          "supportedInterfaces": [{
            "url": "https://gw.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "version": "1",
          "capabilities": {"streaming": true},
          "skills": []
        }
        """#
    }
}

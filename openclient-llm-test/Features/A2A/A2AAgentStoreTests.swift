//
//  A2AAgentStoreTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Adding an agent again: the record of the same card is replaced, and a sign-in made for the old
/// one is never used for a record it does not fit.
@MainActor
final class A2AAgentStoreTests: XCTestCase {
    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!
    private var store: A2AAgentStore!

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
    }

    override func tearDown() async throws {
        store = nil
        keychain = nil
        settings = nil
        try await super.tearDown()
    }

    // MARK: - Endpoint change

    func test_save_newEndpointOrigin_neverSendsTheOldToken() async throws {
        // Given: a signed-in agent whose manager has already served a token.
        let old = makeAgent()
        store.save(old)
        signIn(old)
        let header = try await store.header(for: old)
        XCTAssertEqual(header?.value, "Bearer access-old")

        // When: the same card is added again with an endpoint on another host.
        let new = makeAgent(endpoint: "https://new.example.com/rpc")
        XCTAssertEqual(new.id, old.id)
        store.save(new)

        // Then
        await assertNeedsSignIn(new)
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: new.id))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: new.id))
    }

    func test_header_openChatHoldingTheOldRecord_doesNotBringItsManagerBack() async throws {
        // Given: an agent added again on another host, then signed in to there.
        let old = makeAgent()
        store.save(old)
        let new = makeAgent(endpoint: "https://new.example.com/rpc")
        store.save(new)
        signIn(new, token: "access-new")

        // When: a chat opened before the change asks with the record it holds.
        await assertNeedsSignIn(old)

        // Then: the new record still gets its own token.
        let header = try await store.header(for: new)
        XCTAssertEqual(header?.value, "Bearer access-new")
    }

    func test_save_newPathOnTheSameOrigin_keepsTheSignIn() async throws {
        // Given
        let old = makeAgent()
        store.save(old)
        signIn(old)

        // When
        let new = makeAgent(endpoint: "https://agent.example.com/v2/rpc")
        store.save(new)

        // Then
        let header = try await store.header(for: new)
        XCTAssertEqual(header?.value, "Bearer access-old")
    }

    func test_signIn_agentReplacedWhileTheFlowIsOpen_storesNothingForTheNewRecord() async throws {
        // Given: a sign-in under way when the agent is added again on another host.
        let old = makeAgent()
        let new = makeAgent(endpoint: "https://new.example.com/rpc")
        let settings = try XCTUnwrap(settings)
        let sut = A2AAgentOIDCAuthManager(
            agent: old,
            settingsManager: settings,
            keychainManager: keychain,
            discovery: ReplacingDiscovery(replace: { settings.setA2AAgents([new]) }),
            presentationProvider: StubOIDCPresentationProvider()
        )
        settings.setA2AAgents([old])

        // When
        try await sut.signIn()

        // Then
        XCTAssertEqual(settings.getA2AAgents(), [new])
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: new.id))
    }

    // MARK: - Scope and provider changes

    func test_save_newScopes_buildsAManagerThatRequestsThem() async throws {
        // Given
        let old = makeAgent(scopes: ["openid"])
        store.save(old)
        let oldManager = store.oidcManager(for: old)

        // When
        let new = makeAgent(scopes: ["openid", "tasks"])
        store.save(new)

        // Then
        XCTAssertFalse(store.oidcManager(for: new) === oldManager)
        XCTAssertTrue(store.oidcManager(for: new) === store.oidcManager(for: new))
    }

    func test_save_newSignInProvider_dropsTheOldSignIn() async throws {
        // Given
        let old = makeAgent()
        store.save(old)
        signIn(old)

        // When
        let new = makeAgent(openIDConnectURL: "https://other-id.example.com/.well-known/openid-configuration")
        store.save(new)

        // Then
        await assertNeedsSignIn(new)
    }

    // MARK: - Authentication change

    func test_save_newAuthenticationMethod_dropsTheStoredCredential() async throws {
        // Given: an agent that took a bearer token.
        let old = makeAgent(authentication: .bearerToken)
        store.save(old)
        keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "bearer-old", origin: "https://agent.example.com"), agentID: old.id
        )

        // When: its card now asks for an API key.
        let new = makeAgent(authentication: .apiKey, headerName: "X-Key")
        store.save(new)

        // Then
        await assertNeedsSignIn(new)
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: new.id))
    }

    // MARK: - Legacy ids

    func test_save_replacingARecord_keepsItsLegacyIDs() throws {
        // Given: an agent stored under an id from before ids came from the card.
        store.save(makeAgent(id: "random-id"))

        // When: the same card is added again.
        store.save(makeAgent())

        // Then
        let stored = try XCTUnwrap(store.listAgents().first)
        XCTAssertEqual(store.listAgents().count, 1)
        XCTAssertEqual(stored.legacyIDs, ["random-id"])
        XCTAssertNotNil(store.listAgents().record(named: "random-id"))
    }

    // MARK: - Re-key migration

    func test_listAgents_failedMove_keepsTheOldEntryAndRetriesOnTheNextRead() async throws {
        // Given: an agent stored under an id from before ids came from the card, holding both
        // kinds of Keychain credential and its sign-in metadata.
        let agent = makeAgent(id: "random-id")
        let derived = agent.derivedID
        keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "bearer-old", origin: "https://agent.example.com"), agentID: "random-id"
        )
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: "access-old", refreshToken: nil, expirationDate: nil,
            origin: "https://agent.example.com", issuer: "https://id.example.com"
        ), agentID: "random-id")
        settings.setA2AAgentOAuthMetadata(A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        ), agentID: "random-id")
        settings.setA2AAgents([agent])

        // When: the first read finds the Keychain unwritable, so the move stores nothing.
        keychain.persistsA2AAgentCredentials = false
        keychain.persistsA2AAgentOIDCCredentials = false
        _ = store.listAgents()

        // Then: the record keeps its old id and both entries stay under it.
        XCTAssertEqual(settings.getA2AAgents().first?.id, "random-id")
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: "random-id")?.token, "bearer-old")
        XCTAssertNotNil(keychain.getA2AAgentOIDCCredentials(agentID: "random-id"))
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: derived))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: derived))

        // Then: the sign-in metadata waits under the old id until every write succeeds.
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: "random-id")?.tokenEndpoint,
                       "https://id.example.com/token")
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: derived))

        // When: the next read retries and the writes succeed.
        keychain.persistsA2AAgentCredentials = true
        keychain.persistsA2AAgentOIDCCredentials = true
        let stored = try XCTUnwrap(store.listAgents().first)

        // Then: the record is re-keyed and both entries moved with it.
        XCTAssertEqual(stored.id, derived)
        XCTAssertEqual(stored.legacyIDs, ["random-id"])
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: derived)?.token, "bearer-old")
        XCTAssertNotNil(keychain.getA2AAgentOIDCCredentials(agentID: derived))
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: "random-id"))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: "random-id"))

        // Then: the metadata moved with the credentials and left the old id.
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: derived)?.tokenEndpoint,
                       "https://id.example.com/token")
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: "random-id"))
    }

    func test_listAgents_readFailure_keepsTheRecordUnderItsOldIDForTheNextRead() throws {
        // Given: an agent stored under an id from before ids came from the card, holding a
        // credential, and a Keychain whose reads fail.
        let agent = makeAgent(id: "random-id")
        let derived = agent.derivedID
        keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "bearer-old", origin: "https://agent.example.com"), agentID: "random-id"
        )
        settings.setA2AAgentOAuthMetadata(A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        ), agentID: "random-id")
        settings.setA2AAgents([agent])
        keychain.failsA2AAgentCredentialReads = true

        // When: the first read meets a Keychain read failure, so the move stores nothing.
        _ = store.listAgents()

        // Then: the record keeps its old id, the credential stays under it, and the metadata
        // waits there too.
        XCTAssertEqual(settings.getA2AAgents().first?.id, "random-id")
        XCTAssertEqual(keychain.a2aAgentCredentials["random-id"]?.token, "bearer-old")
        XCTAssertNil(keychain.a2aAgentCredentials[derived])
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: "random-id")?.tokenEndpoint,
                       "https://id.example.com/token")
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: derived))

        // When: the next read retries and the read succeeds.
        keychain.failsA2AAgentCredentialReads = false
        let stored = try XCTUnwrap(store.listAgents().first)

        // Then: the record is re-keyed and the credential moved with it.
        XCTAssertEqual(stored.id, derived)
        XCTAssertEqual(stored.legacyIDs, ["random-id"])
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: derived)?.token, "bearer-old")
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: "random-id"))
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: derived)?.tokenEndpoint,
                       "https://id.example.com/token")
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: "random-id"))
    }

    func test_save_failedMove_storesTheRecordUnderItsOldIDForTheNextRead() async throws {
        // Given: an agent added under an id from before ids came from the card, and a Keychain
        // that cannot be written to.
        keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "bearer-old", origin: "https://agent.example.com"), agentID: "random-id"
        )
        keychain.persistsA2AAgentCredentials = false

        // When
        store.save(makeAgent(id: "random-id"))

        // Then: the record is stored under its old id, and the credential stays under it.
        let stored = try XCTUnwrap(settings.getA2AAgents().first)
        XCTAssertEqual(stored.id, "random-id")
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: "random-id")?.token, "bearer-old")
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: stored.derivedID))

        // When: the Keychain becomes writable and the agent list is read.
        keychain.persistsA2AAgentCredentials = true
        let rekeyed = try XCTUnwrap(store.listAgents().first)

        // Then: the failed move is retried and succeeds.
        XCTAssertEqual(rekeyed.id, rekeyed.derivedID)
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: rekeyed.derivedID)?.token, "bearer-old")
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: "random-id"))
    }

    // MARK: - Helpers

    private func makeAgent(
        id: String? = nil,
        endpoint: String = "https://agent.example.com/rpc",
        authentication: A2AAgentAuthentication = .openIDConnect,
        headerName: String? = nil,
        openIDConnectURL: String = "https://id.example.com/.well-known/openid-configuration",
        scopes: [String] = []
    ) -> A2AAgentRecord {
        A2AAgentRecord(
            id: id,
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: endpoint,
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: authentication,
            headerName: headerName,
            cardOpenIDConnectURL: authentication == .openIDConnect ? openIDConnectURL : nil,
            scopes: scopes
        )
    }

    private func signIn(_ agent: A2AAgentRecord, token: String = "access-old") {
        let origin = URL(string: agent.endpointURL).map(A2AAgentOrigin.originString(from:)) ?? ""
        // No revocation endpoint, so dropping the sign-in sends nothing over the network.
        settings.setA2AAgentOAuthMetadata(A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        ), agentID: agent.id)
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: token, refreshToken: nil, expirationDate: nil,
            origin: origin, issuer: "https://id.example.com"
        ), agentID: agent.id)
    }

    private func assertNeedsSignIn(
        _ agent: A2AAgentRecord, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await store.header(for: agent)
            XCTFail("Expected the agent to need sign-in", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? A2AError, .authenticationRequired, file: file, line: line)
        }
    }
}

// MARK: - ReplacingDiscovery

/// Answers discovery like the stub does, after replacing the agent the sign-in was started for.
private struct ReplacingDiscovery: A2AOIDCDiscovering {
    let replace: @MainActor @Sendable () -> Void

    func discoverConfiguration(discoveryURL: URL) async throws -> A2AOIDCConfiguration {
        await replace()
        return try await StubOIDCDiscoveryResolver().discoverConfiguration(discoveryURL: discoveryURL)
    }
}

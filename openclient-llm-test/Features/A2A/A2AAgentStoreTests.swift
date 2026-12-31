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
        await store.save(old)
        signIn(old)
        let header = try await store.header(for: old)
        XCTAssertEqual(header?.value, "Bearer access-old")

        // When: the same card is added again with an endpoint on another host.
        let new = makeAgent(endpoint: "https://new.example.com/rpc")
        XCTAssertEqual(new.id, old.id)
        await store.save(new)

        // Then
        await assertNeedsSignIn(new)
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: new.credentialKey ?? new.id))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: new.credentialKey ?? new.id))
    }

    func test_header_openChatHoldingTheOldRecord_doesNotBringItsManagerBack() async throws {
        // Given: an agent added again on another host, then signed in to there.
        let old = makeAgent()
        await store.save(old)
        let new = makeAgent(endpoint: "https://new.example.com/rpc")
        await store.save(new)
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
        await store.save(old)
        signIn(old)

        // When
        let new = makeAgent(endpoint: "https://agent.example.com/v2/rpc")
        await store.save(new)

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

        // When: replacing the identity cancels the old flow; cancellation is expected, but no
        // tokens from that flow may be committed for the replacement record.
        do {
            try await sut.signIn()
        } catch {
            XCTAssertTrue(error is CancellationError, "Unexpected sign-in failure: \(error)")
        }

        // Then
        XCTAssertEqual(settings.getA2AAgents(), [new])
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: new.credentialKey ?? new.id))
    }

    // MARK: - Scope and provider changes

    func test_save_newScopes_buildsAManagerThatRequestsThem() async throws {
        // Given
        let old = makeAgent(scopes: ["openid"])
        await store.save(old)
        let oldManager = store.oidcManager(for: old)

        // When
        let new = makeAgent(scopes: ["openid", "tasks"])
        await store.save(new)

        // Then
        XCTAssertFalse(store.oidcManager(for: new) === oldManager)
        XCTAssertTrue(store.oidcManager(for: new) === store.oidcManager(for: new))
    }

    func test_save_newSignInProvider_dropsTheOldSignIn() async throws {
        // Given
        let old = makeAgent()
        await store.save(old)
        signIn(old)

        // When
        let new = makeAgent(openIDConnectURL: "https://other-id.example.com/.well-known/openid-configuration")
        await store.save(new)

        // Then
        await assertNeedsSignIn(new)
    }

    // MARK: - Authentication change

    func test_save_newAuthenticationMethod_dropsTheStoredCredential() async throws {
        // Given: an agent that took a bearer token.
        let old = makeAgent(authentication: .bearerToken)
        await store.save(old)
        keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "bearer-old", origin: "https://agent.example.com"), agentID: old.id
        )

        // When: its card now asks for an API key.
        let new = makeAgent(authentication: .apiKey, headerName: "X-Key")
        await store.save(new)

        // Then
        await assertNeedsSignIn(new)
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: new.credentialKey ?? new.id))
    }

    // MARK: - Legacy ids

    func test_save_replacingARecord_keepsItsLegacyIDs() async throws {
        // Given: an agent stored under an id from before ids came from the card.
        await store.save(makeAgent(id: "random-id"))

        // When: the same card is added again.
        await store.save(makeAgent())

        // Then
        let stored = try XCTUnwrap(store.listAgents().first)
        XCTAssertEqual(store.listAgents().count, 1)
        XCTAssertEqual(stored.legacyIDs, ["random-id"])
        XCTAssertNotNil(store.listAgents().record(named: "random-id"))
    }

    // MARK: - Re-key migration

    func test_refreshAgents_failedMove_keepsTheOldEntryAndRetriesOnTheNextRefresh() async throws {
        // Given: an OIDC agent stored under an id from before ids came from the card, holding
        // credentials and sign-in metadata.
        let agent = makeAgent(id: "random-id")
        let derived = agent.derivedID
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
        XCTAssertNotNil(keychain.getA2AAgentOIDCCredentials(agentID: "random-id"))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: derived))

        // Then: the sign-in metadata waits under the old id until every write succeeds.
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: "random-id")?.tokenEndpoint,
                       "https://id.example.com/token")
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: derived))

        // When: the next refresh retries and the writes succeed.
        keychain.persistsA2AAgentCredentials = true
        keychain.persistsA2AAgentOIDCCredentials = true
        let stored = try XCTUnwrap(store.refreshAgents().first)
        let sharedKey = stored.credentialKey ?? derived

        // Then: the record is re-keyed and both entries moved with it.
        XCTAssertEqual(stored.id, derived)
        XCTAssertEqual(stored.legacyIDs, ["random-id"])
        XCTAssertNotNil(keychain.getA2AAgentOIDCCredentials(agentID: sharedKey))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: derived))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: "random-id"))

        // Then: the metadata moved with the credentials and left the old id.
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: sharedKey)?.tokenEndpoint,
                       "https://id.example.com/token")
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: derived))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: "random-id"))
    }

    func test_listAgents_readFailure_keepsTheRecordUnderItsOldIDForTheNextRead() throws {
        // Given: an agent stored under an id from before ids came from the card, holding a
        // credential, and a Keychain whose reads fail.
        let agent = makeAgent(id: "random-id", authentication: .bearerToken)
        let derived = agent.derivedID
        keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "bearer-old", origin: "https://agent.example.com"), agentID: "random-id"
        )
        settings.setA2AAgents([agent])
        keychain.failsA2AAgentCredentialReads = true

        // When: the first read meets a Keychain read failure, so the move stores nothing.
        _ = store.listAgents()

        // Then: the record keeps its old id, the credential stays under it, and the metadata
        // waits there too.
        XCTAssertEqual(settings.getA2AAgents().first?.id, "random-id")
        XCTAssertEqual(keychain.a2aAgentCredentials["random-id"]?.token, "bearer-old")
        XCTAssertNil(keychain.a2aAgentCredentials[derived])
        // When: the next refresh retries and the read succeeds.
        keychain.failsA2AAgentCredentialReads = false
        let stored = try XCTUnwrap(store.refreshAgents().first)
        let sharedKey = stored.credentialKey ?? derived

        // Then: the record is re-keyed and the credential moved with it.
        XCTAssertEqual(stored.id, derived)
        XCTAssertEqual(stored.legacyIDs, ["random-id"])
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: sharedKey)?.token, "bearer-old")
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: derived))
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: "random-id"))
    }

    func test_save_failedMove_storesTheRecordUnderItsOldIDForTheNextRead() async throws {
        // Given: an agent added under an id from before ids came from the card, and a Keychain
        // that cannot be written to.
        keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "bearer-old", origin: "https://agent.example.com"), agentID: "random-id"
        )
        keychain.persistsA2AAgentCredentials = false

        // When
        await store.save(makeAgent(id: "random-id", authentication: .bearerToken))

        // Then: the record is stored under its old id, and the credential stays under it.
        let stored = try XCTUnwrap(settings.getA2AAgents().first)
        XCTAssertEqual(stored.id, "random-id")
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: "random-id")?.token, "bearer-old")
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: stored.derivedID))

        // When: the Keychain becomes writable and the agents are refreshed.
        keychain.persistsA2AAgentCredentials = true
        let rekeyed = try XCTUnwrap(store.refreshAgents().first)
        let sharedKey = rekeyed.credentialKey ?? rekeyed.derivedID

        // Then: the failed move is retried and succeeds.
        XCTAssertEqual(rekeyed.id, rekeyed.derivedID)
        XCTAssertEqual(keychain.getA2AAgentCredential(agentID: sharedKey)?.token, "bearer-old")
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: rekeyed.derivedID))
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: "random-id"))
    }

    // MARK: - Lifecycle durability

    func test_delete_failedCleanup_retainsRetryIDAndPostsOnlyAfterRetry() async throws {
        // Given: a signed-in agent whose OIDC read temporarily fails during deletion.
        let agent = makeAgent()
        await store.save(agent)
        let stored = try XCTUnwrap(store.listAgents().first)
        let credentialKey = try XCTUnwrap(stored.credentialKey)
        signIn(stored)
        var notificationCount = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .a2aAgentDidDelete, object: nil, queue: nil
        ) { _ in notificationCount += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        keychain.failsA2AAgentOIDCCredentialReads = true

        // When: cleanup cannot read the token, deletion is not reported as successful.
        await store.delete(agentID: stored.id)

        // Then: the record and token remain, the ID is retained, and no notification is posted.
        XCTAssertEqual(settings.getA2AAgents().count, 1)
        XCTAssertNotNil(keychain.a2aAgentOIDCCredentials[credentialKey])
        XCTAssertTrue(store.retiredCredentialIDs[credentialKey]?.contains(credentialKey) == true)
        XCTAssertEqual(notificationCount, 0)

        // When: the next deletion retries the retained ID after the read recovers.
        keychain.failsA2AAgentOIDCCredentialReads = false
        await store.delete(agentID: stored.id)

        // Then: cleanup and the record deletion complete once, with one notification.
        XCTAssertTrue(settings.getA2AAgents().isEmpty)
        XCTAssertNil(keychain.a2aAgentOIDCCredentials[credentialKey])
        XCTAssertNil(store.retiredCredentialIDs[credentialKey])
        XCTAssertEqual(notificationCount, 1)
    }

    func test_moveIdentityData_commitFailure_restoresSourceCredentialsAndMetadata() throws {
        // Given: an identity move whose record-list commit will fail.
        let agent = makeAgent(id: "random-id")
        let derived = agent.derivedID
        let credentials = A2AAgentOIDCCredentials(
            accessToken: "access-old", refreshToken: nil, expirationDate: nil,
            origin: "https://agent.example.com", issuer: "https://id.example.com"
        )
        let metadata = A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        )
        keychain.setA2AAgentOIDCCredentials(credentials, agentID: agent.id)
        settings.setA2AAgentOAuthMetadata(metadata, agentID: agent.id)

        // When: every local write succeeds but the record commit is rejected.
        let moved = store.moveIdentityData(from: agent.id, to: derived, commit: { false })

        // Then: the move is not reported successful and the source remains usable.
        XCTAssertFalse(moved)
        XCTAssertEqual(keychain.getA2AAgentOIDCCredentials(agentID: agent.id), credentials)
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: derived))
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: agent.id), metadata)
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: derived))
    }

    // MARK: - Shared sign-in lifecycle

    func test_signOut_agentsSharingASignIn_signsOutEveryOneAndRemovesTheEntry() async throws {
        // Given: two agents on the same host and issuer share one sign-in.
        let first = makeAgent()
        let second = makeAgent(
            card: "https://agent.example.com/.well-known/second-card.json",
            endpoint: "https://agent.example.com/other"
        )
        await store.save(first)
        await store.save(second)
        signIn(first)
        let credentialKey = try XCTUnwrap(first.credentialKey)
        XCTAssertEqual(second.credentialKey, credentialKey)
        XCTAssertTrue(store.hasValidCredential(for: second))

        // When: either one is signed out.
        let affected = await store.signOut(agentID: second.id)

        // Then: both lose the sign-in, the entry is gone, and both records remain.
        XCTAssertEqual(Set(affected.map(\.id)), Set([first.id, second.id]))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: credentialKey))
        XCTAssertEqual(settings.getA2AAgents().count, 2)
        await assertNeedsSignIn(first)
        await assertNeedsSignIn(second)
    }

    func test_delete_lastAgentOfASignIn_removesTheEntry() async throws {
        // Given
        let agent = makeAgent()
        await store.save(agent)
        signIn(agent)
        let credentialKey = try XCTUnwrap(agent.credentialKey)

        // When
        await store.delete(agentID: agent.id)

        // Then
        XCTAssertTrue(settings.getA2AAgents().isEmpty)
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: credentialKey))
    }

    func test_delete_oneOfTwoAgents_keepsTheSharedEntry() async throws {
        // Given
        let removed = makeAgent()
        let kept = makeAgent(
            card: "https://agent.example.com/.well-known/second-card.json",
            endpoint: "https://agent.example.com/other"
        )
        await store.save(removed)
        await store.save(kept)
        signIn(removed)
        let credentialKey = try XCTUnwrap(removed.credentialKey)

        // When
        await store.delete(agentID: removed.id)

        // Then: the other agent still sends the token.
        XCTAssertEqual(settings.getA2AAgents().map(\.id), [kept.id])
        let header = try await store.header(for: kept)
        XCTAssertEqual(header?.value, "Bearer access-old")
        XCTAssertNotNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
    }

    func test_signOut_failedRevocation_keepsTheSignInForRetry() async throws {
        // Given: the authorization server refuses the revocation.
        let store = makeStoreWithRevocation(status: 400)
        let agent = makeAgent()
        await store.save(agent)
        signIn(agent, revocationEndpoint: "https://id.example.com/revoke")
        let credentialKey = try XCTUnwrap(agent.credentialKey)

        // When
        let affected = await store.signOut(agentID: agent.id)

        // Then: nothing is signed out and the entry is still there.
        XCTAssertTrue(affected.isEmpty)
        XCTAssertNotNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        XCTAssertEqual(settings.getA2AAgents().map(\.id), [agent.id])
        XCTAssertTrue(store.retiredCredentialIDs[credentialKey]?.contains(credentialKey) == true)
        XCTAssertEqual(RevocationStubURLProtocol.statusCodes, [400])

        // When: the server accepts it.
        RevocationStubURLProtocol.statusCode = 200
        let retried = await store.signOut(agentID: agent.id)

        // Then
        XCTAssertEqual(retried.map(\.id), [agent.id])
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
    }

    func test_signOut_failedWriteAfterRevocation_doesNotRestoreTheRevokedTokens() async throws {
        // Given: the revocation succeeds but the retry bookkeeping cannot be written.
        let store = makeStoreWithRevocation(status: 200)
        let agent = makeAgent()
        await store.save(agent)
        signIn(agent, revocationEndpoint: "https://id.example.com/revoke")
        let credentialKey = try XCTUnwrap(agent.credentialKey)
        settings.failsA2AProvenanceStateWrites = true

        // When
        let affected = await store.signOut(agentID: agent.id)

        // Then: sign-out is not reported, the record stays, and the dead tokens are not put back.
        XCTAssertTrue(affected.isEmpty)
        XCTAssertEqual(settings.getA2AAgents().map(\.id), [agent.id])
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: credentialKey)?.revocationEndpoint, "https://id.example.com/revoke")
        await assertNeedsSignIn(agent)
    }

    func test_listAgents_conflictingLegacyAndSharedSignIn_keepsTheSharedOne() throws {
        // Given: a record under an old id with its own sign-in, while the shared entry already
        // holds a different one.
        let agent = makeAgent(id: "random-id")
        let credentialKey = try XCTUnwrap(agent.credentialKey)
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: "legacy-access", refreshToken: nil, expirationDate: nil,
            origin: "https://agent.example.com", issuer: "https://id.example.com"
        ), agentID: agent.id)
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: "shared-access", refreshToken: nil, expirationDate: nil,
            origin: "https://agent.example.com", issuer: "https://id.example.com"
        ), agentID: credentialKey)
        settings.setA2AAgents([agent])

        // When
        let listed = store.listAgents()

        // Then: the record is re-keyed and reads the shared sign-in.
        XCTAssertEqual(listed.map(\.id), [agent.derivedID])
        XCTAssertEqual(settings.getA2AAgents().map(\.id), [agent.derivedID])
        XCTAssertEqual(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey)?.accessToken, "shared-access")
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: agent.id))
    }

    // MARK: - Helpers

    private func makeStoreWithRevocation(status: Int) -> A2AAgentStore {
        RevocationStubURLProtocol.statusCode = status
        return A2AAgentStore(
            settingsManager: settings,
            keychainManager: keychain,
            revokeSession: RevocationStubURLProtocol.session
        )
    }

    private func makeAgent(
        id: String? = nil,
        card: String = "https://agent.example.com/.well-known/agent-card.json",
        endpoint: String = "https://agent.example.com/rpc",
        authentication: A2AAgentAuthentication = .openIDConnect,
        headerName: String? = nil,
        openIDConnectURL: String = "https://id.example.com/.well-known/openid-configuration",
        scopes: [String] = []
    ) -> A2AAgentRecord {
        A2AAgentRecord(
            id: id,
            cardURL: card,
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

    private func signIn(
        _ agent: A2AAgentRecord,
        token: String = "access-old",
        revocationEndpoint: String? = nil
    ) {
        let origin = URL(string: agent.endpointURL).map(A2AAgentOrigin.originString(from:)) ?? ""
        // No revocation endpoint, so dropping the sign-in sends nothing over the network.
        settings.setA2AAgentOAuthMetadata(A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: revocationEndpoint
        ), agentID: agent.credentialKey ?? agent.id)
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: token, refreshToken: "refresh-old", expirationDate: nil,
            origin: origin, issuer: "https://id.example.com"
        ), agentID: agent.credentialKey ?? agent.id)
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

// MARK: - RevocationStubURLProtocol

/// Answers every revocation with one status code and records them in order.
private final class RevocationStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var statusCodes: [Int] = []

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Self.self]
        return URLSession(configuration: configuration)
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.statusCodes.append(Self.statusCode)
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: Self.statusCode, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

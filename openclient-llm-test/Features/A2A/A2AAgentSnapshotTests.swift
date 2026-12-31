//
//  A2AAgentSnapshotTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import XCTest
@testable import openclient_llm

/// What the views read of the agents and their sign-ins comes from memory, and every change to
/// either reaches it.
@MainActor
final class A2AAgentSnapshotTests: XCTestCase {
    // MARK: - Properties

    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!
    private var store: A2AAgentStore!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        store = makeStore()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RejectingTokenURLProtocol.self]
        OIDURLSessionProvider.setSession(URLSession(configuration: configuration))
    }

    override func tearDown() async throws {
        OIDURLSessionProvider.setSession(.shared)
        store = nil
        keychain = nil
        settings = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Rendering

    func test_rendering_readsNoKeychainEntryAndDecodesNoAgentList() async {
        // Given: three agents, one of each kind of sign-in, a chat with one and the picker.
        let bearer = await store.save(makeAgent("bearer", authentication: .bearerToken))
        let oidc = await store.save(makeAgent("oidc", authentication: .openIDConnect))
        await store.save(makeAgent("open", authentication: .none))
        XCTAssertTrue(store.setCredential(for: bearer, token: "token"))
        let chat = makeChat(with: bearer)
        let picker = ChatTargetAgentsModel(a2aAgentStore: store)
        picker.load()
        keychain.a2aReadCount = 0
        settings.a2aAgentsReadCount = 0

        // When: a hundred frames read what the history rows, the chat and the picker show.
        for _ in 0..<100 {
            XCTAssertEqual(store.listAgents().record(named: bearer.id)?.name, "bearer")
            XCTAssertFalse(chat.engine.isSignedOut)
            XCTAssertNil(chat.composerNotice)
            _ = chat.canSend
            XCTAssertTrue(picker.needsSignIn(.a2a(oidc)))
        }

        // Then
        XCTAssertEqual(keychain.a2aReadCount, 0)
        XCTAssertEqual(settings.a2aAgentsReadCount, 0)
    }

    func test_firstRead_beforeTheLaunchRefresh_loadsTheAgents() {
        settings.setA2AAgents([makeAgent("bearer", authentication: .bearerToken)])

        XCTAssertEqual(makeStore().listAgents().map(\.name), ["bearer"])
    }

    // MARK: - Tests — Sign-in and sign-out

    func test_signInAndSignOut_reachTheOpenChatAndThePickerAtOnce() async throws {
        // Given: a chat and a picker on an agent that is not signed in.
        let agent = await store.save(makeAgent("oidc", authentication: .openIDConnect))
        let chat = makeChat(with: agent)
        let picker = ChatTargetAgentsModel(a2aAgentStore: store)
        picker.load()
        XCTAssertTrue(chat.engine.isSignedOut)
        XCTAssertTrue(picker.needsSignIn(.a2a(agent)))

        // When: the sign-in lands elsewhere in the app.
        let signedIn = observesChange { _ = chat.engine.isSignedOut; _ = picker.needsSignIn(.a2a(agent)) }
        try await store.oidcManager(for: agent).signIn()

        // Then
        await fulfillment(of: [signedIn], timeout: 1)
        XCTAssertFalse(chat.engine.isSignedOut)
        XCTAssertFalse(picker.needsSignIn(.a2a(agent)))

        // When: the agent is signed out elsewhere. The stub's sign-in names a revocation endpoint,
        // which has no part here.
        dropRevocationEndpoint(of: agent)
        let signedOut = observesChange { _ = chat.engine.isSignedOut; _ = picker.needsSignIn(.a2a(agent)) }
        await store.signOut(agentID: agent.id)

        // Then
        await fulfillment(of: [signedOut], timeout: 1)
        XCTAssertTrue(chat.engine.isSignedOut)
        XCTAssertTrue(picker.needsSignIn(.a2a(agent)))
    }

    func test_refreshWithoutAChange_tellsNoViewOfIt() async {
        let agent = await store.save(makeAgent("bearer", authentication: .bearerToken))
        let changed = observesChange { _ = self.store.listAgents(); _ = self.store.isSignedIn(agent) }
        changed.isInverted = true

        store.refreshAgents()

        await fulfillment(of: [changed], timeout: 0.1)
    }

    func test_rejectedTokenRefresh_readsAsSignedOut() async throws {
        // Given: a sign-in whose access token has expired.
        let agent = await store.save(makeAgent("oidc", authentication: .openIDConnect))
        try storeSignIn(for: agent, expirationDate: Date().addingTimeInterval(-60))
        store.refreshAgents()
        XCTAssertTrue(store.isSignedIn(agent))

        // When: the provider rejects the refresh a send asks for.
        do {
            _ = try await store.header(for: agent)
            XCTFail("Expected the refresh to be rejected")
        } catch {
            XCTAssertEqual(error as? A2AError, .authenticationRequired)
        }

        // Then
        XCTAssertFalse(store.isSignedIn(agent))
    }

    func test_send_readsTheCredentialItself() async throws {
        // Given: a credential stored after the snapshot was taken, and one removed after it.
        let agent = await store.save(makeAgent("bearer", authentication: .bearerToken))
        XCTAssertTrue(store.setCredential(for: agent, token: "first"))
        let key = try XCTUnwrap(agent.credentialKey)
        keychain.a2aAgentCredentials[key] = A2AAgentCredential(
            token: "second", origin: "https://bearer.example.com", credentialKey: key
        )

        // Then: the request carries what the Keychain holds now.
        let header = try await store.header(for: agent)
        XCTAssertEqual(header?.value, "Bearer second")
    }

    // MARK: - Tests — Failed reads

    func test_failedKeychainRead_isNotSignedOut() async throws {
        // Given: two signed-in agents, one on each kind of credential.
        let bearer = await store.save(makeAgent("bearer", authentication: .bearerToken))
        let oidc = await store.save(makeAgent("oidc", authentication: .openIDConnect))
        XCTAssertTrue(store.setCredential(for: bearer, token: "token"))
        try storeSignIn(for: oidc)

        // When: the Keychain cannot be read, on a refresh and on a launch.
        keychain.failsA2AAgentCredentialReads = true
        keychain.failsA2AAgentOIDCCredentialReads = true
        store.refreshAgents()
        let launched = makeStore()
        launched.refreshAgents()

        // Then
        for agent in [bearer, oidc] {
            XCTAssertTrue(store.isSignedIn(agent))
            XCTAssertTrue(launched.isSignedIn(agent))
        }

        // When: it can be read again and one credential is gone.
        keychain.failsA2AAgentCredentialReads = false
        keychain.failsA2AAgentOIDCCredentialReads = false
        keychain.a2aAgentCredentials = [:]
        store.refreshAgents()

        // Then
        XCTAssertFalse(store.isSignedIn(bearer))
        XCTAssertTrue(store.isSignedIn(oidc))
    }

    func test_publishSnapshot_movesNoCredential() throws {
        // Given: a sign-in still stored under the id the agent had before ids came from its card.
        let agent = makeAgent("oidc", authentication: .openIDConnect, id: "random-id")
        settings.setA2AAgents([agent])
        try storeSignIn(for: agent, at: "random-id")
        let stored = keychain.a2aAgentOIDCCredentials

        // When: a refresh of tokens settles before the agents were read.
        store.publishSnapshot()

        // Then: nothing moved, so what the refresh stored is where it looks for it.
        XCTAssertEqual(keychain.a2aAgentOIDCCredentials, stored)
        XCTAssertEqual(settings.getA2AAgents().map(\.id), ["random-id"])

        // And: the refresh of the agents moves it.
        store.refreshAgents()
        XCTAssertNil(keychain.a2aAgentOIDCCredentials["random-id"])
        XCTAssertTrue(store.isSignedIn(agent))
    }

    // MARK: - Tests — Delete

    func test_delete_isInTheSnapshotWhenTheDeletionIsAnnounced() async {
        let agent = await store.save(makeAgent("open", authentication: .none))
        var listed: [String]?
        let store = store
        let observer = NotificationCenter.default.addObserver(
            forName: .a2aAgentDidDelete, object: nil, queue: nil
        ) { _ in
            MainActor.assumeIsolated { listed = store?.listAgents().map(\.id) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await store?.delete(agentID: agent.id)

        XCTAssertEqual(listed, [])
    }

    // MARK: - Helpers

    private func makeStore() -> A2AAgentStore {
        A2AAgentStore(
            settingsManager: settings,
            keychainManager: keychain,
            oidcDiscovery: StubOIDCDiscoveryResolver(),
            oidcPresentationProvider: StubOIDCPresentationProvider()
        )
    }

    private func makeAgent(
        _ name: String, authentication: A2AAgentAuthentication, id: String? = nil
    ) -> A2AAgentRecord {
        A2AAgentRecord(
            id: id,
            cardURL: "https://\(name).example.com/.well-known/agent-card.json",
            endpointURL: "https://\(name).example.com/rpc",
            tenant: "",
            name: name,
            description: "",
            skills: [],
            authentication: authentication,
            cardOpenIDConnectURL: authentication == .openIDConnect
                ? "https://id.example.com/.well-known/openid-configuration" : nil
        )
    }

    private func makeChat(with record: A2AAgentRecord) -> AgentChatSession {
        let agent = A2AAgentSummary(a2a: record)
        let store = store
        let engine = A2ATurnEngine(
            agent: agent,
            a2aRepository: ScriptedA2ARepository(),
            conversationRepository: MockConversationRepository(),
            isSignedIn: { store?.isSignedIn(record) ?? false }
        )
        return AgentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: agent)
    }

    private func storeSignIn(
        for agent: A2AAgentRecord, at id: String? = nil, expirationDate: Date? = nil
    ) throws {
        let key = try XCTUnwrap(id ?? agent.credentialKey)
        settings.setA2AAgentOAuthMetadata(makeMetadata(), agentID: key)
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: "access", refreshToken: "refresh", expirationDate: expirationDate,
            origin: agent.endpointOrigin ?? "", issuer: "https://id.example.com"
        ), agentID: key)
    }

    private func dropRevocationEndpoint(of agent: A2AAgentRecord) {
        settings.setA2AAgentOAuthMetadata(makeMetadata(), agentID: agent.credentialKey ?? agent.id)
    }

    private func makeMetadata() -> A2AAgentOAuthMetadata {
        A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        )
    }

    private func observesChange(of read: () -> Void) -> XCTestExpectation {
        let changed = expectation(description: "the change is observed")
        withObservationTracking(read) { changed.fulfill() }
        return changed
    }
}

// MARK: - RejectingTokenURLProtocol

/// A token endpoint that turns every refresh token down.
private final class RejectingTokenURLProtocol: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: 400, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"error":"invalid_grant"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

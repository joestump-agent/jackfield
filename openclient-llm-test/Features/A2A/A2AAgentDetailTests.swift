//
//  A2AAgentDetailTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// An agent's details page: who it is signed in as, the status line its row shows, and the card
/// its server serves now.
@MainActor
final class A2AAgentDetailTests: XCTestCase {
    // MARK: - Properties

    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!
    private var store: A2AAgentStore!

    private let oidcAgent = A2AAgentRecord(
        cardURL: "https://agent.example.com/.well-known/agent-card.json",
        endpointURL: "https://agent.example.com/rpc",
        tenant: "",
        name: "OIDC agent",
        description: "",
        skills: [],
        authentication: .openIDConnect,
        cardOpenIDConnectURL: "https://id.example.com/.well-known/openid-configuration"
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        store = A2AAgentStore(
            settingsManager: settings,
            keychainManager: keychain,
            oidcDiscovery: StubOIDCDiscoveryResolver(),
            oidcPresentationProvider: StubOIDCPresentationProvider()
        )
        StubOIDCPresentationProvider.idToken = Self.idToken(["preferred_username": "joe", "email": "joe@example.com"])
    }

    override func tearDown() async throws {
        StubOIDCPresentationProvider.idToken = nil
        store = nil
        keychain = nil
        settings = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Principal

    func test_label_prefersTheUsernameThenEmailThenNameThenSubject() {
        XCTAssertEqual(
            A2AOIDCPrincipal.label(fromIDToken: Self.idToken(["preferred_username": "joe", "sub": "1"])), "joe"
        )
        XCTAssertEqual(A2AOIDCPrincipal.label(fromIDToken: Self.idToken(["email": "j@example.com", "sub": "1"])),
                       "j@example.com")
        XCTAssertEqual(A2AOIDCPrincipal.label(fromIDToken: Self.idToken(["name": "Joe", "sub": "1"])), "Joe")
        XCTAssertEqual(A2AOIDCPrincipal.label(fromIDToken: Self.idToken(["sub": "1"])), "1")
        XCTAssertNil(A2AOIDCPrincipal.label(fromIDToken: "not a token"))
        XCTAssertNil(A2AOIDCPrincipal.label(fromIDToken: nil))
    }

    func test_signIn_accessTokenAgent_keepsWhoItIsForButNotTheIDToken() async throws {
        // Given
        let agent = await store.save(oidcAgent)

        // When
        try await store.oidcManager(for: agent).signIn()

        // Then
        XCTAssertEqual(store.signedInPrincipal(for: agent), "joe")
        let stored = try XCTUnwrap(keychain.getA2AAgentOIDCCredentials(agentID: agent.credentialKey ?? agent.id))
        XCTAssertNil(stored.idToken)
    }

    func test_refreshedCredentials_withoutANewIDToken_keepThePrincipal() throws {
        // Given
        var previous = A2AAgentOIDCCredentials(
            accessToken: "old", refreshToken: "refresh", expirationDate: nil,
            origin: "https://agent.example.com", issuer: "https://id.example.com"
        )
        previous.principal = "joe"
        let tokens = AppAuthOIDCTokenSet(accessToken: "new", refreshToken: "refresh", expirationDate: nil)

        // When
        let refreshed = try XCTUnwrap(A2AAgentOIDCAuthManager.refreshedCredentials(
            from: tokens, refreshToken: "refresh", origin: previous.origin, issuer: previous.issuer,
            previous: previous, sending: .accessToken
        ))

        // Then
        XCTAssertEqual(refreshed.accessToken, "new")
        XCTAssertEqual(refreshed.principal, "joe")
    }

    // MARK: - Tests — Status

    func test_signInStatus_namesWhoTheAgentIsSignedInAs() async throws {
        // Given
        let agent = await store.save(oidcAgent)
        let sut = makeViewModel()
        sut.send(.viewAppeared)
        XCTAssertEqual(sut.signInStatus(for: agent), String(localized: "Not signed in"))
        XCTAssertFalse(sut.offersSignOut(for: agent))

        // When
        try await store.oidcManager(for: agent).signIn()
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.signInStatus(for: agent), String(localized: "Signed in as \("joe")"))
        XCTAssertTrue(sut.offersSignOut(for: agent))
        XCTAssertFalse(sut.offersSignIn(for: agent))
    }

    func test_signInStatus_anonymousAgent_needsNoSignIn() async {
        // Given
        let agent = await store.save(A2AAgentRecord(
            cardURL: "https://open.example.com/.well-known/agent-card.json",
            endpointURL: "https://open.example.com/rpc", tenant: "", name: "Open", description: "",
            skills: [], authentication: .none
        ))
        let sut = makeViewModel()
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.signInStatus(for: agent), String(localized: "No sign-in needed"))
        XCTAssertFalse(sut.offersSignOut(for: agent))
    }

    // MARK: - Tests — Card

    func test_detailAppeared_fetchesTheCurrentCard() async throws {
        // Given
        let agent = await store.save(oidcAgent)
        let sut = makeViewModel(fetchCard: { _ in try A2AAgentCard.decode(Data(Self.card.utf8)) })

        // When
        sut.send(.detailAppeared(agentID: agent.id))
        await waitUntil { sut.cards[agent.id] != .loading }

        // Then
        guard case .loaded(let card) = sut.cards[agent.id] else {
            return XCTFail("Expected the card, got \(String(describing: sut.cards[agent.id]))")
        }
        XCTAssertEqual(card.version, "2.1")
        XCTAssertEqual(A2AAgentDetailView.capabilities(card.capabilities), String(localized: "Streaming"))
    }

    func test_detailAppeared_unreachableCard_saysWhy() async {
        // Given
        let agent = await store.save(oidcAgent)
        let sut = makeViewModel(fetchCard: { _ in throw A2AError.transportFailure })

        // When
        sut.send(.detailAppeared(agentID: agent.id))
        await waitUntil { sut.cards[agent.id] != .loading }

        // Then
        XCTAssertEqual(sut.cards[agent.id], .failed(A2AError.transportFailure.localizedDescription))
    }

    // MARK: - Helpers

    private func makeViewModel(
        fetchCard: (@Sendable (URL) async throws -> A2AAgentCard)? = nil
    ) -> A2AServersViewModel {
        A2AServersViewModel(
            catalog: A2AAgentCatalog(settingsManager: settings, store: store, fetchCard: fetchCard),
            store: store,
            keychainManager: keychain
        )
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        var attempts = 0
        while !condition(), attempts < 200 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
    }

    private static func idToken(_ extraClaims: [String: Any]) -> String {
        let now = Int(Date().timeIntervalSince1970)
        var claims: [String: Any] = ["iss": "https://id.example.com", "aud": "jackfield", "iat": now, "exp": now + 3600]
        claims.merge(extraClaims) { _, new in new }
        if claims["sub"] == nil { claims["sub"] = "person-1" }
        return [["alg": "none"], claims].map { part in
            let data = (try? JSONSerialization.data(withJSONObject: part)) ?? Data()
            return data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }.joined(separator: ".") + ".signature"
    }

    private nonisolated static let card = #"""
    {
      "name": "OIDC agent",
      "description": "",
      "supportedInterfaces": [{
        "url": "https://agent.example.com/rpc",
        "protocolBinding": "JSONRPC",
        "protocolVersion": "1.0"
      }],
      "version": "2.1",
      "capabilities": {"streaming": true},
      "skills": []
    }
    """#
}

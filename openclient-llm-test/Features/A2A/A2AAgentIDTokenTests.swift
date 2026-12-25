//
//  A2AAgentIDTokenTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 25/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import XCTest
@testable import openclient_llm

/// An agent set to be sent the ID token: what is asked for, kept, sent and refreshed.
@MainActor
final class A2AAgentIDTokenTests: XCTestCase {
    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!
    private let agentID = "agent-1"

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        StubOIDCPresentationProvider.capturedScopes = nil
        StubOIDCPresentationProvider.idToken = nil
        TokenEndpointURLProtocol.response = [:]
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TokenEndpointURLProtocol.self]
        OIDURLSessionProvider.setSession(URLSession(configuration: configuration))
    }

    override func tearDown() async throws {
        OIDURLSessionProvider.setSession(.shared)
        StubOIDCPresentationProvider.idToken = nil
        settings = nil
        keychain = nil
        try await super.tearDown()
    }

    // MARK: - Scopes

    func test_signIn_idToken_requestsGroupsWhenTheProviderListsIt() async throws {
        StubOIDCPresentationProvider.idToken = makeIDToken(expiresIn: 3600)

        try await makeSUT(token: .idToken, scopesSupported: ["openid", "groups"]).signIn()

        XCTAssertEqual(
            StubOIDCPresentationProvider.capturedScopes,
            ["openid", "profile", "email", "offline_access", "groups"]
        )
    }

    func test_signIn_idToken_leavesGroupsOutWhenTheProviderDoesNotListIt() async throws {
        StubOIDCPresentationProvider.idToken = makeIDToken(expiresIn: 3600)

        try await makeSUT(token: .idToken, scopesSupported: ["openid"]).signIn()

        XCTAssertEqual(
            StubOIDCPresentationProvider.capturedScopes, ["openid", "profile", "email", "offline_access"]
        )
    }

    func test_signIn_accessToken_neverRequestsGroupsNorKeepsTheIDToken() async throws {
        StubOIDCPresentationProvider.idToken = makeIDToken(expiresIn: 3600)
        let sut = makeSUT(token: .accessToken, scopesSupported: ["openid", "groups"])

        try await sut.signIn()

        XCTAssertEqual(
            StubOIDCPresentationProvider.capturedScopes, ["openid", "profile", "email", "offline_access"]
        )
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: agentID)?.idToken)
        let sent = try await sut.validAccessToken()
        XCTAssertEqual(sent, "access-1")
    }

    // MARK: - Sign-in

    func test_signIn_idToken_isWhatTheAgentIsSent() async throws {
        let idToken = makeIDToken(expiresIn: 3600)
        StubOIDCPresentationProvider.idToken = idToken
        let sut = makeSUT(token: .idToken)

        try await sut.signIn()

        let sent = try await sut.validAccessToken()
        XCTAssertEqual(sent, idToken)
    }

    func test_signIn_responseWithoutAnIDToken_failsAndStoresNothing() async throws {
        let sut = makeSUT(token: .idToken)

        await assertThrows(.invalidResponse) { try await sut.signIn() }

        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: agentID))
    }

    func test_validAccessToken_storedForAnotherOrigin_neverSendsTheIDToken() async throws {
        store(idToken: makeIDToken(expiresIn: 3600), expiresIn: 3600, origin: "https://other.example.com")

        await assertThrows(.authenticationRequired) { _ = try await self.makeSUT(token: .idToken).validAccessToken() }
    }

    func test_validAccessToken_onlyAnAccessTokenStored_requiresSignIn() async throws {
        store(idToken: nil, expiresIn: nil)

        await assertThrows(.authenticationRequired) { _ = try await self.makeSUT(token: .idToken).validAccessToken() }
    }

    // MARK: - Refresh

    func test_validAccessToken_expiringIDToken_isRefreshedEvenWhileTheAccessTokenIsGood() async throws {
        // Given: the access token has an hour left and the ID token has seconds.
        store(idToken: makeIDToken(expiresIn: 5), expiresIn: 5)
        let renewed = makeIDToken(expiresIn: 3600)
        TokenEndpointURLProtocol.response = [
            "access_token": "access-2", "token_type": "Bearer", "expires_in": 3600, "id_token": renewed
        ]

        let sent = try await makeSUT(token: .idToken).validAccessToken()

        XCTAssertEqual(sent, renewed)
        let stored = try XCTUnwrap(keychain.getA2AAgentOIDCCredentials(agentID: agentID))
        XCTAssertEqual(stored.idToken, renewed)
        XCTAssertEqual(stored.refreshToken, "refresh-1", "a response without a refresh token keeps the old one")
    }

    func test_validAccessToken_refreshWithoutAnIDToken_requiresSignInAgain() async throws {
        store(idToken: makeIDToken(expiresIn: 5), expiresIn: 5)
        TokenEndpointURLProtocol.response = [
            "access_token": "access-2", "token_type": "Bearer", "expires_in": 3600
        ]

        await assertThrows(.authenticationRequired) { _ = try await self.makeSUT(token: .idToken).validAccessToken() }

        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: agentID))
    }

    // MARK: - Saved data

    func test_recordsAndHostSettingsSavedBeforeTheChoice_sendTheAccessToken() throws {
        let record = try JSONDecoder().decode(A2AAgentRecord.self, from: Data("""
            {"id":"a","cardURL":"https://a.example.com","endpointURL":"https://a.example.com","tenant":"",
             "name":"A","description":"","skills":[],"authentication":"openIDConnect"}
            """.utf8))
        let host = try JSONDecoder().decode(A2AHostSignIn.self, from: Data("""
            {"origin":"https://a.example.com","issuer":"https://id.example.com"}
            """.utf8))
        let credentials = try JSONDecoder().decode(A2AAgentOIDCCredentials.self, from: Data("""
            {"accessToken":"access","origin":"https://a.example.com","issuer":"https://id.example.com"}
            """.utf8))

        XCTAssertEqual(record.signInToken, .accessToken)
        XCTAssertEqual(host.token, .accessToken)
        XCTAssertNil(credentials.idToken)
    }

    func test_store_reKeyingAnAgent_keepsTheTokenChoice() throws {
        let sut = A2AAgentStore(settingsManager: settings, keychainManager: keychain)

        sut.save(makeAgent(token: .idToken))

        let stored = try XCTUnwrap(sut.listAgents().first)
        XCTAssertNotEqual(stored.id, agentID)
        XCTAssertEqual(stored.signInToken, .idToken)
    }

    func test_store_changingTheTokenChoice_dropsTheOldSignIn() throws {
        let sut = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        sut.save(makeAgent(token: .accessToken))
        let id = try XCTUnwrap(sut.listAgents().first).id
        store(idToken: nil, expiresIn: nil, agentID: id)

        sut.save(makeAgent(token: .idToken))

        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: id))
    }

    // MARK: - Helpers

    private func makeAgent(token: A2ASignInToken) -> A2AAgentRecord {
        A2AAgentRecord(
            id: agentID,
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "OIDC agent",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://id.example.com/.well-known/openid-configuration",
            signInToken: token
        )
    }

    private func makeSUT(token: A2ASignInToken, scopesSupported: [String] = []) -> A2AAgentOIDCAuthManager {
        let agent = makeAgent(token: token)
        settings.setA2AAgents([agent])
        return A2AAgentOIDCAuthManager(
            agent: agent,
            settingsManager: settings,
            keychainManager: keychain,
            discovery: StubOIDCDiscoveryResolver(scopesSupported: scopesSupported),
            presentationProvider: StubOIDCPresentationProvider()
        )
    }

    private func store(
        idToken: String?,
        expiresIn: TimeInterval?,
        origin: String = "https://agent.example.com",
        agentID: String = "agent-1"
    ) {
        var credentials = A2AAgentOIDCCredentials(
            accessToken: "access-1",
            refreshToken: "refresh-1",
            expirationDate: Date().addingTimeInterval(3600),
            origin: origin,
            issuer: "https://id.example.com"
        )
        credentials.idToken = idToken
        credentials.idTokenExpirationDate = expiresIn.map { Date().addingTimeInterval($0) }
        keychain.setA2AAgentOIDCCredentials(credentials, agentID: agentID)
        settings.setA2AAgentOAuthMetadata(A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        ), agentID: agentID)
    }

    /// An unsigned token with the claims AppAuth checks. The app never verifies the signature; the
    /// server the token is sent to does.
    private func makeIDToken(expiresIn: TimeInterval) -> String {
        let now = Date().timeIntervalSince1970
        let claims: [String: Any] = [
            "iss": "https://id.example.com", "sub": "person-1", "aud": "jackfield",
            "iat": Int(now), "exp": Int(now + expiresIn), "groups": ["family"]
        ]
        return [["alg": "none"], claims].map { part in
            let data = (try? JSONSerialization.data(withJSONObject: part)) ?? Data()
            return data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }.joined(separator: ".") + ".signature"
    }

    private func assertThrows(_ expected: A2AError, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("Expected \(expected)")
        } catch {
            XCTAssertEqual(error as? A2AError, expected)
        }
    }
}

// MARK: - TokenEndpointURLProtocol

/// Answers the token endpoint with a fixed JSON body.
private final class TokenEndpointURLProtocol: URLProtocol {
    nonisolated(unsafe) static var response: [String: Any] = [:]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let body = try? JSONSerialization.data(withJSONObject: Self.response),
              let answer = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
              ) else { return }
        client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

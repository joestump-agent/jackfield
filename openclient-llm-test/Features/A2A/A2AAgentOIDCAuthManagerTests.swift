//
//  A2AAgentOIDCAuthManagerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import XCTest
@testable import openclient_llm

@MainActor
final class A2AAgentOIDCAuthManagerTests: XCTestCase {
    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!
    private let agentID = "agent-1"

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        StubOIDCPresentationProvider.capturedScopes = nil
        StubOIDCPresentationProvider.capturedClientID = nil
    }

    override func tearDown() async throws {
        settings = nil
        keychain = nil
        try await super.tearDown()
    }

    // MARK: - Sign-in

    func test_signIn_storesTheDiscoveredMetadataAndCredentials() async throws {
        // Given
        let sut = makeSUT()

        // When
        try await sut.signIn()

        // Then: the discovery document's endpoints are stored for later refreshes.
        let metadata = try XCTUnwrap(settings.getA2AAgentOAuthMetadata(agentID: credentialKey))
        XCTAssertEqual(metadata.issuer, "https://id.example.com")
        XCTAssertEqual(metadata.authorizationEndpoint, "https://id.example.com/authorize")
        XCTAssertEqual(metadata.tokenEndpoint, "https://id.example.com/token")
        XCTAssertEqual(metadata.revocationEndpoint, "https://id.example.com/revoke")

        // And: the tokens come back from the flow and are stored against the agent.
        let credentials = try XCTUnwrap(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        XCTAssertEqual(credentials.accessToken, "access-1")
        XCTAssertEqual(credentials.refreshToken, "refresh-1")
        XCTAssertEqual(credentials.origin, "https://agent.example.com")
        XCTAssertEqual(credentials.issuer, "https://id.example.com")
    }

    func test_signIn_requestsTheCardsScopesWithOpenIDEnsured() async throws {
        // Given: a card whose requirement asked for scopes that already include openid.
        let sut = makeSUT(scopes: ["openid", "profile", "email"])

        // When
        try await sut.signIn()

        // Then
        XCTAssertEqual(StubOIDCPresentationProvider.capturedScopes, ["openid", "profile", "email"])
        XCTAssertEqual(StubOIDCPresentationProvider.capturedClientID, "jackfield")
    }

    func test_signIn_scopesWithoutOpenID_getsOpenIDPrepended() async throws {
        // Given: a card whose requirement named scopes but not openid.
        let sut = makeSUT(scopes: ["email"])

        // When
        try await sut.signIn()

        // Then
        XCTAssertEqual(StubOIDCPresentationProvider.capturedScopes, ["openid", "email"])
    }

    // MARK: - Access tokens

    func test_validAccessToken_returnsTheStoredTokenWhenNotExpiring() async throws {
        // Given
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: "access-stored",
            refreshToken: "refresh-stored",
            expirationDate: Date().addingTimeInterval(3600),
            origin: "https://agent.example.com",
            issuer: "https://id.example.com"
        ), agentID: credentialKey)
        let sut = makeSUT()

        // When
        let token = try await sut.validAccessToken()

        // Then
        XCTAssertEqual(token, "access-stored")
    }

    func test_validAccessToken_originMismatch_throwsAuthenticationRequired() async throws {
        // Given: credentials stored for a different origin than the agent's endpoint.
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: "access-stored",
            refreshToken: "refresh-stored",
            expirationDate: Date().addingTimeInterval(3600),
            origin: "https://other.example.com",
            issuer: "https://id.example.com"
        ), agentID: credentialKey)
        let sut = makeSUT()

        // When / Then
        do {
            _ = try await sut.validAccessToken()
            XCTFail("Expected an origin mismatch to require sign-in")
        } catch {
            XCTAssertEqual(error as? A2AError, .authenticationRequired)
        }
    }

    func test_validAccessToken_withoutCredentials_throwsAuthenticationRequired() async throws {
        // Given
        let sut = makeSUT()

        // When / Then
        do {
            _ = try await sut.validAccessToken()
            XCTFail("Expected missing credentials to require sign-in")
        } catch {
            XCTAssertEqual(error as? A2AError, .authenticationRequired)
        }
    }

    // MARK: - Delete revokes

    func test_delete_revokesTheTokensBeforeRemovingTheAgent() async throws {
        // Given: a store holding a signed-in OIDC agent whose tokens are in the Keychain.
        let revokeConfiguration = URLSessionConfiguration.ephemeral
        revokeConfiguration.protocolClasses =
            [RevokeRecordingURLProtocol.self] + (revokeConfiguration.protocolClasses ?? [])
        let store = A2AAgentStore(
            settingsManager: settings,
            keychainManager: keychain,
            oidcDiscovery: StubOIDCDiscoveryResolver(),
            oidcPresentationProvider: StubOIDCPresentationProvider(),
            revokeSession: URLSession(configuration: revokeConfiguration)
        )
        let agent = A2AAgentRecord(
            id: agentID,
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "OIDC agent",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://id.example.com/.well-known/openid-configuration"
        )
        await store.save(agent)
        // Saving re-keys the record to the id its card derives, so the store now holds it under
        // that id and the id it carried before stays on the record as a legacy id.
        let stored = try XCTUnwrap(store.listAgents().first)
        XCTAssertEqual(stored.id, stored.derivedID)
        XCTAssertTrue(stored.legacyIDs.contains(agentID))
        try await store.oidcManager(for: stored).signIn()
        XCTAssertNotNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        RevokeRecordingURLProtocol.requests.removeAll()

        // When
        await store.delete(agentID: stored.id)

        // Then: the agent and its tokens are gone from the device...
        XCTAssertTrue(settings.getA2AAgents().isEmpty)
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: credentialKey))

        // ...and the revocation reached the authorization server with the refresh token.
        var attempts = 0
        while RevokeRecordingURLProtocol.requests.isEmpty, attempts < 200 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
        let request = try XCTUnwrap(RevokeRecordingURLProtocol.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://id.example.com/revoke")
        XCTAssertEqual(request.httpMethod, "POST")
        let bodyData = try XCTUnwrap(request.httpBody)
        let bodyString = try XCTUnwrap(String(bytes: bodyData, encoding: .utf8))
        XCTAssertEqual(bodyString, "token=refresh-1&token_type_hint=refresh_token&client_id=jackfield")
    }

    func test_revoke_refreshTokenWithPlus_carriesItAsPercent2B() async throws {
        // Given: a refresh token holding `+`, which a form body read as form-encoded would
        // otherwise turn into a space.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses =
            [RevokeRecordingURLProtocol.self] + (configuration.protocolClasses ?? [])
        RevokeRecordingURLProtocol.requests.removeAll()

        // When
        await AppAuthOIDCManager.revoke(
            endpoint: URL(string: "https://id.example.com/revoke")!,
            clientID: "jackfield",
            refreshToken: "ref+resh-1",
            session: URLSession(configuration: configuration)
        )

        // Then
        let request = try XCTUnwrap(RevokeRecordingURLProtocol.requests.first)
        let body = try XCTUnwrap(String(bytes: try XCTUnwrap(request.httpBody), encoding: .utf8))
        XCTAssertEqual(body, "token=ref%2Bresh-1&token_type_hint=refresh_token&client_id=jackfield")
    }

    // MARK: - Snapshot and refresh audit regressions

    func test_currentIdentityMatches_rejectsAConflictingOwnerOfAnIntersectingAlias() throws {
        // Given: one saved owner has the expected identity and another owner shares its alias.
        let sut = makeSUT()
        let original = makeAgent()
        let conflicting = A2AAgentRecord(
            id: "conflicting-agent",
            cardURL: "https://other.example.com/.well-known/agent-card.json",
            endpointURL: "https://other.example.com/rpc",
            tenant: "",
            name: "Other agent",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://other-id.example.com/.well-known/openid-configuration",
            legacyIDs: [original.id]
        )
        let identity = try XCTUnwrap(original.credentialIdentity)

        // When / Then: a matching owner cannot hide a conflicting owner of the same alias.
        XCTAssertFalse(sut.currentIdentityMatches(
            identity,
            credentialKey: try XCTUnwrap(original.credentialKey),
            in: [original, conflicting]
        ))
    }

    func test_currentIdentityMatches_rejectsAConflictingOwnerInTheTransitiveAliasComponent() throws {
        // Given: the conflicting record does not intersect the original record directly, but it
        // does intersect another owner which does.
        let sut = makeSUT()
        let original = makeAgent()
        let middle = A2AAgentRecord(
            id: "middle-agent",
            cardURL: "https://middle.example.com/.well-known/agent-card.json",
            endpointURL: original.endpointURL,
            tenant: "",
            name: "Middle agent",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: original.cardOpenIDConnectURL,
            legacyIDs: [original.id]
        )
        let conflicting = A2AAgentRecord(
            id: "conflicting-agent",
            cardURL: "https://other.example.com/.well-known/agent-card.json",
            endpointURL: "https://other.example.com/rpc",
            tenant: "",
            name: "Other agent",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://other-id.example.com/.well-known/openid-configuration",
            legacyIDs: [middle.id]
        )
        let identity = try XCTUnwrap(original.credentialIdentity)

        // When / Then
        XCTAssertFalse(sut.currentIdentityMatches(
            identity,
            credentialKey: try XCTUnwrap(original.credentialKey),
            in: [original, middle, conflicting]
        ))
    }

    func test_currentIdentityMatches_allowsMultipleOwnersWithTheSameIdentity() throws {
        // Given: two records share an alias but describe the same sign-in identity.
        let sut = makeSUT()
        let original = makeAgent()
        let sameIdentity = A2AAgentRecord(
            id: "same-identity-agent",
            cardURL: "https://same.example.com/.well-known/agent-card.json",
            endpointURL: original.endpointURL,
            tenant: "",
            name: "Same identity",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: original.cardOpenIDConnectURL,
            legacyIDs: [original.id]
        )
        let identity = try XCTUnwrap(original.credentialIdentity)

        // When / Then
        XCTAssertTrue(sut.currentIdentityMatches(
            identity,
            credentialKey: try XCTUnwrap(original.credentialKey),
            in: [original, sameIdentity]
        ))
    }

    func test_validateSnapshot_rejectsAnUnprovenancedStorageKey() throws {
        // Given: a snapshot names an entry that is not the canonical key or a proven legacy key.
        let sut = makeSUT()
        let snapshot = try sut.makeAuthorizationSnapshot(
            credentials: nil,
            metadata: nil,
            credentialReadFailed: false,
            storageKey: "another-account",
            metadataKey: credentialKey
        )

        // When / Then
        XCTAssertThrowsError(try sut.validateSnapshot(snapshot))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: "another-account"))
    }

    func test_commitAuthorization_rejectsInsecureMetadataBeforeWriting() throws {
        // Given: discovery is valid, but the metadata that would be stored is not.
        let sut = makeSUT()
        let snapshot = try sut.makeAuthorizationSnapshot(
            credentials: nil,
            metadata: nil,
            credentialReadFailed: false
        )
        let metadata = A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "http://id.example.com/token",
            revocationEndpoint: "https://id.example.com/revoke"
        )
        let tokens = AppAuthOIDCTokenSet(
            accessToken: "access-new",
            refreshToken: "refresh-new",
            expirationDate: Date().addingTimeInterval(3600)
        )

        // When / Then: no credential or metadata write is allowed.
        XCTAssertThrowsError(try sut.commitAuthorization(
            snapshot: snapshot,
            configuration: validConfiguration(),
            tokens: tokens,
            metadata: metadata
        ))
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey))
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: credentialKey))
    }

    func test_commitAuthorization_rejectsForeignStoredCredentialsWithoutWritingMetadata() throws {
        // Given: the canonical entry contains another origin/issuer's credential value.
        let sut = makeSUT()
        let foreign = A2AAgentOIDCCredentials(
            accessToken: "foreign-access",
            refreshToken: "foreign-refresh",
            expirationDate: Date().addingTimeInterval(3600),
            origin: "https://other.example.com",
            issuer: "https://other-id.example.com"
        )
        keychain.setA2AAgentOIDCCredentials(foreign, agentID: credentialKey)
        let snapshot = try sut.makeAuthorizationSnapshot(
            credentials: foreign,
            metadata: nil,
            credentialReadFailed: false
        )
        let metadata = validMetadata()

        // When / Then
        XCTAssertThrowsError(try sut.commitAuthorization(
            snapshot: snapshot,
            configuration: validConfiguration(),
            tokens: AppAuthOIDCTokenSet(
                accessToken: "access-new",
                refreshToken: "refresh-new",
                expirationDate: Date().addingTimeInterval(3600)
            ),
            metadata: metadata
        ))
        XCTAssertEqual(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey), foreign)
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: credentialKey))
    }

    func test_validAccessToken_insecureStoredMetadata_doesNotRefreshOrWrite() async throws {
        // Given: an expired credential has a refresh token, but its stored token endpoint is
        // plain HTTP on a non-loopback host.
        let sut = makeSUT()
        let expired = A2AAgentOIDCCredentials(
            accessToken: "access-expired",
            refreshToken: "refresh-stored",
            expirationDate: Date().addingTimeInterval(-3600),
            origin: "https://agent.example.com",
            issuer: "https://id.example.com"
        )
        keychain.setA2AAgentOIDCCredentials(expired, agentID: credentialKey)
        let metadata = A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "http://id.example.com/token",
            revocationEndpoint: nil
        )
        settings.setA2AAgentOAuthMetadata(metadata, agentID: credentialKey)

        // When / Then: validation fails before a network request or a credential write.
        do {
            _ = try await sut.validAccessToken()
            XCTFail("Expected insecure stored metadata to be rejected")
        } catch {
            XCTAssertEqual(error as? A2AError, .authenticationRequired)
        }
        XCTAssertEqual(keychain.getA2AAgentOIDCCredentials(agentID: credentialKey), expired)
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: credentialKey), metadata)
    }

    func test_refreshKey_distinguishesStorageContextEvenWithTheSameCredentialSnapshot() throws {
        // Given: only the actual storage key changes; credential key, generation, and values stay
        // identical. These must not be the same reservation identity.
        let sut = makeSUT()
        let canonical = try sut.makeAuthorizationSnapshot(
            credentials: nil,
            metadata: nil,
            credentialReadFailed: false
        )
        let legacyContext = try sut.makeAuthorizationSnapshot(
            credentials: nil,
            metadata: nil,
            credentialReadFailed: false,
            storageKey: "legacy-storage",
            metadataKey: credentialKey
        )

        // When / Then
        XCTAssertNotEqual(RefreshKey(snapshot: canonical), RefreshKey(snapshot: legacyContext))
    }

    // MARK: - Helpers

    private var credentialKey: String { makeAgent().credentialKey ?? agentID }

    private func validConfiguration() -> A2AOIDCConfiguration {
        A2AOIDCConfiguration(
            issuer: URL(string: "https://id.example.com")!,
            authorizationEndpoint: URL(string: "https://id.example.com/authorize")!,
            tokenEndpoint: URL(string: "https://id.example.com/token")!,
            revocationEndpoint: URL(string: "https://id.example.com/revoke")!
        )
    }

    private func validMetadata() -> A2AAgentOAuthMetadata {
        A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: "https://id.example.com/revoke"
        )
    }

    private func makeAgent(scopes: [String] = []) -> A2AAgentRecord {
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
            scopes: scopes
        )
    }

    private func makeSUT(scopes: [String] = []) -> A2AAgentOIDCAuthManager {
        let agent = makeAgent(scopes: scopes)
        // The manager is built for a saved agent, the way the store builds it.
        settings.setA2AAgents([agent])
        return A2AAgentOIDCAuthManager(
            agent: agent,
            settingsManager: settings,
            keychainManager: keychain,
            discovery: StubOIDCDiscoveryResolver(),
            presentationProvider: StubOIDCPresentationProvider()
        )
    }
}

// MARK: - RevokeRecordingURLProtocol

/// Records the requests a revocation session sends so a test can assert on the revocation POST.
private final class RevokeRecordingURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // URLSession may hand the request over with its body in a stream instead of httpBody.
        var recorded = request
        if recorded.httpBody == nil, let stream = recorded.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                data.append(contentsOf: buffer.prefix(read))
            }
            stream.close()
            recorded.httpBody = data
        }
        Self.requests.append(recorded)
        let responseURL = recorded.url ?? URL(fileURLWithPath: "/")
        guard let response = HTTPURLResponse(
            url: responseURL, statusCode: 200, httpVersion: nil, headerFields: nil
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

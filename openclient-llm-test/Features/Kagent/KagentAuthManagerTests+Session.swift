//
//  KagentAuthManagerTests+Session.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KagentAuthManagerSessionTests: XCTestCase {
    // MARK: - Properties

    private var fixture: KagentAuthTestFixture!
    private var keychain: MockKeychainManager { fixture.keychain }
    private var settings: MockSettingsManager { fixture.settings }

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        fixture = KagentAuthTestFixture()
    }

    override func tearDown() async throws {
        fixture = nil
        try await super.tearDown()
    }

    // MARK: - Tests — origin binding

    func test_validAccessToken_serverOnAnotherOrigin_refusesTokenAndSignsOut() async {
        // Given
        let revoked = expectation(description: "refresh token revoked")
        setServerURL("https://other.test")
        let sut = fixture.makeSUT(performRevoke: { endpoint, clientID, refreshToken in
            XCTAssertEqual(endpoint.absoluteString, "https://kagent.test/revoke")
            XCTAssertEqual(clientID, "client-1")
            XCTAssertEqual(refreshToken, "refresh-1")
            revoked.fulfill()
        })

        // When / Then
        await fixture.assertThrows(KagentAuthError.signInRequired) { _ = try await sut.validAccessToken() }
        await fulfillment(of: [revoked], timeout: 5)
        XCTAssertNil(keychain.getKagentCredentials())
        XCTAssertFalse(sut.isSignedIn)
    }

    func test_validAccessToken_forAnotherOrigin_refusesTokenAndKeepsSession() async {
        // Given: a client that was built for the server the user has since replaced in Settings
        let sut = fixture.makeSUT(performRevoke: { _, _, _ in XCTFail("The session must be kept") })

        // When / Then
        await fixture.assertThrows(KagentAuthError.signInRequired) {
            _ = try await sut.validAccessToken(for: "https://previous.test")
        }
        await fixture.assertThrows(KagentAuthError.signInRequired) {
            _ = try await sut.accessToken(replacing: "access-1", for: "https://previous.test")
        }
        XCTAssertEqual(keychain.getKagentCredentials(), KagentAuthTestFixture.storedCredentials())
        XCTAssertTrue(sut.isSignedIn)
    }

    func test_validAccessToken_forAnotherOrigin_expiredToken_doesNotRefresh() async {
        // Given
        fixture.now = KagentAuthTestFixture.now.addingTimeInterval(3_600)
        let sut = fixture.makeSUT(performRefresh: { _ in
            XCTFail("A caller for another origin must not spend the refresh token")
            throw URLError(.badServerResponse)
        })

        // When / Then
        await fixture.assertThrows(KagentAuthError.signInRequired) {
            _ = try await sut.validAccessToken(for: "https://previous.test")
        }
        XCTAssertEqual(keychain.getKagentCredentials(), KagentAuthTestFixture.storedCredentials())
    }

    func test_serverConfigurationDidChange_sameOriginPathChange_keepsSession() async {
        // Given
        setServerURL("https://kagent.test/other/path/")
        let sut = fixture.makeSUT(performRevoke: { _, _, _ in XCTFail("The origin did not change") })

        // When
        await sut.serverConfigurationDidChange()

        // Then
        XCTAssertTrue(sut.isSignedIn)
        XCTAssertEqual(keychain.getKagentCredentials()?.accessToken, "access-1")
    }

    func test_serverConfigurationDidChange_anotherOrigin_signsOutAndRevokes() async {
        // Given
        setServerURL("http://kagent.test:8080")
        let sut = fixture.makeSUT(performRevoke: { _, _, _ in })

        // When
        await sut.serverConfigurationDidChange()

        // Then
        XCTAssertNil(keychain.getKagentCredentials())
        XCTAssertNil(settings.getKagentOAuthMetadata())
        XCTAssertFalse(sut.isSignedIn)
    }

    func test_serverConfigurationDidChange_invalidURL_signsOut() async {
        // Given
        setServerURL("not a url")
        let sut = fixture.makeSUT(performRevoke: { _, _, _ in })

        // When
        await sut.serverConfigurationDidChange()

        // Then
        XCTAssertNil(keychain.getKagentCredentials())
        XCTAssertFalse(sut.isSignedIn)
    }

    // MARK: - Tests — sign-in and restore

    func test_signIn_storesTokensForOriginAndResolvesPrincipal() async throws {
        // Given
        let discovery = StubKagentDiscovery(configuration: KagentAuthTestFixture.oidc)
        let sut = fixture.makeSUT(
            authorize: { request in
                XCTAssertEqual(request.clientID, "client-1")
                XCTAssertEqual(request.redirectURL.absoluteString, "jackfield://kagent-oauth-callback")
                XCTAssertEqual(request.scopes, ["openid", "profile", "email", "offline_access"])
                return KagentTokenSet(
                    accessToken: "access-9", refreshToken: "refresh-9",
                    expirationDate: KagentAuthTestFixture.now.addingTimeInterval(300)
                )
            },
            discovery: discovery
        )

        // When
        try await sut.signIn()

        // Then
        XCTAssertEqual(discovery.recordedIssuers, [KagentAuthTestFixture.url("https://kagent.test")])
        let credentials = try XCTUnwrap(keychain.getKagentCredentials())
        XCTAssertEqual(credentials.accessToken, "access-9")
        XCTAssertEqual(credentials.origin, "https://kagent.test")
        XCTAssertEqual(credentials.principalLabel, "joe")
        XCTAssertEqual(sut.principal, KagentPrincipal(id: "user-1", label: "joe"))
    }

    func test_signIn_serverRejectsIssuedToken_signsOutAndThrowsSignInRequired() async {
        // Given: kagent answers the freshly issued token as unauthenticated
        let revoked = expectation(description: "refresh token revoked")
        let sut = fixture.makeSUT(
            authorize: { _ in KagentTokenSet(accessToken: "access-9", refreshToken: "refresh-9", expirationDate: nil) },
            performRevoke: { _, _, refreshToken in
                XCTAssertEqual(refreshToken, "refresh-9")
                revoked.fulfill()
            },
            fetchPrincipal: { _ in throw KagentAuthError.signInRequired }
        )

        // When
        await fixture.assertThrows(KagentAuthError.signInRequired) { try await sut.signIn() }

        // Then: a session the server refuses is not left behind as signed in
        await fulfillment(of: [revoked], timeout: 5)
        XCTAssertNil(keychain.getKagentCredentials())
        XCTAssertNil(settings.getKagentOAuthMetadata())
        XCTAssertFalse(sut.isSignedIn)
    }

    func test_signIn_serverNeverAnswers_signsOutAndThrowsServerUnreachable() async {
        // Given: the token was issued, but nothing answers at the server URL, as with a mistyped host
        let revoked = expectation(description: "refresh token revoked")
        let sut = fixture.makeSUT(
            authorize: { _ in KagentTokenSet(accessToken: "access-9", refreshToken: "refresh-9", expirationDate: nil) },
            performRevoke: { _, _, refreshToken in
                XCTAssertEqual(refreshToken, "refresh-9")
                revoked.fulfill()
            },
            fetchPrincipal: { _ in throw KagentAuthError.serverUnreachable }
        )

        // When
        await fixture.assertThrows(KagentAuthError.serverUnreachable) { try await sut.signIn() }

        // Then: a session no server ever answered for is not left behind as signed in
        await fulfillment(of: [revoked], timeout: 5)
        XCTAssertNil(keychain.getKagentCredentials())
        XCTAssertNil(settings.getKagentOAuthMetadata())
        XCTAssertFalse(sut.isSignedIn)
        XCTAssertNil(sut.principal)
    }

    func test_signIn_serverUnavailable_keepsSession() async {
        // Given: the token was issued and the server answered, but could not confirm the user yet
        let sut = fixture.makeSUT(
            authorize: { _ in KagentTokenSet(accessToken: "access-9", refreshToken: "refresh-9", expirationDate: nil) },
            performRevoke: { _, _, _ in XCTFail("A transient failure must not sign out") },
            fetchPrincipal: { _ in throw KagentAuthError.principalUnavailable }
        )

        // When
        await fixture.assertThrows(KagentAuthError.principalUnavailable) { try await sut.signIn() }

        // Then
        XCTAssertEqual(keychain.getKagentCredentials()?.accessToken, "access-9")
        XCTAssertTrue(sut.isSignedIn)
    }

    func test_signIn_configuredIssuer_discoversThatIssuer() async throws {
        // Given
        fixture.settings.setKagentServerConfiguration(KagentServerConfiguration(
            serverURL: "https://kagent.test", issuerURL: "https://id.example.com/", clientID: "client-1"
        ))
        let discovery = StubKagentDiscovery(configuration: KagentAuthTestFixture.oidc)
        let sut = fixture.makeSUT(
            authorize: { _ in KagentTokenSet(accessToken: "access-9", refreshToken: nil, expirationDate: nil) },
            discovery: discovery
        )

        // When
        try await sut.signIn()

        // Then
        XCTAssertEqual(discovery.recordedIssuers, [KagentAuthTestFixture.url("https://id.example.com/")])
    }

    func test_signIn_missingClientID_throwsClientNotConfigured() async {
        // Given
        fixture.settings.setKagentServerConfiguration(KagentServerConfiguration(
            serverURL: "https://kagent.test", issuerURL: "", clientID: "  "
        ))
        let sut = fixture.makeSUT(authorize: { _ in
            XCTFail("Sign-in must not start without a client ID")
            throw KagentAuthError.signInFailed
        })

        // When / Then
        await fixture.assertThrows(KagentAuthError.clientNotConfigured) { try await sut.signIn() }
    }

    func test_init_storedSessionForConfiguredOrigin_restoresPrincipal() {
        // Given
        keychain.setKagentCredentials(KagentAuthTestFixture.storedCredentials())

        // When
        let sut = fixture.makeSUT()

        // Then
        XCTAssertTrue(sut.isSignedIn)
        XCTAssertEqual(sut.principal?.label, "joe")
    }

    func test_init_storedSessionForAnotherOrigin_discardsIt() async {
        // Given
        setServerURL("https://other.test")
        let revoked = expectation(description: "revoked")

        // When
        let sut = fixture.makeSUT(performRevoke: { _, _, _ in revoked.fulfill() })

        // Then
        XCTAssertFalse(sut.isSignedIn)
        await fulfillment(of: [revoked], timeout: 5)
        XCTAssertNil(keychain.getKagentCredentials())
    }

    // MARK: - Tests — sign-out

    func test_signOut_clearsTokensMetadataAndInMemoryState() async {
        // Given
        let revoked = expectation(description: "revoked")
        let sut = fixture.makeSUT(performRevoke: { endpoint, clientID, refreshToken in
            XCTAssertEqual(endpoint.absoluteString, "https://kagent.test/revoke")
            XCTAssertEqual(clientID, "client-1")
            XCTAssertEqual(refreshToken, "refresh-1")
            revoked.fulfill()
        })
        XCTAssertTrue(sut.isSignedIn)

        // When
        await sut.signOut()

        // Then
        await fulfillment(of: [revoked], timeout: 5)
        XCTAssertNil(keychain.getKagentCredentials())
        XCTAssertNil(settings.getKagentOAuthMetadata())
        XCTAssertFalse(sut.isSignedIn)
        XCTAssertNil(sut.principal)
        await fixture.assertThrows(KagentAuthError.signInRequired) { _ = try await sut.validAccessToken() }
    }

    func test_signOut_withoutRefreshToken_skipsRevocation() async {
        // Given
        keychain.setKagentCredentials(KagentCredentials(
            accessToken: "access-1", refreshToken: nil, accessTokenExpirationDate: nil,
            origin: "https://kagent.test", principalID: nil, principalLabel: nil
        ))
        let sut = fixture.makeSUT(performRevoke: { _, _, _ in XCTFail("Nothing to revoke") })

        // When
        await sut.signOut()

        // Then
        XCTAssertNil(keychain.getKagentCredentials())
        XCTAssertFalse(sut.isSignedIn)
    }

    // MARK: - Tests — app data reset

    func test_signIn_appDataResetWhileTheClientIDLoads_endsAsCancelledWithoutOpeningTheBrowser() async throws {
        // Given: Reset App Data lands while sign-in still loads its configuration, before any
        // authorization flow exists to fail.
        let fixture = try XCTUnwrap(fixture)
        let gate = TestAsyncGate()
        let now = KagentAuthTestFixture.now
        let registration = GatedKagentClientRegistration(gate: gate)
        let sut = KagentAuthManager(
            settingsManager: fixture.settings,
            keychainManager: fixture.keychain,
            discovery: StubKagentDiscovery(configuration: KagentAuthTestFixture.oidc),
            registration: registration,
            authorize: { _ in XCTFail("The browser must not open after a reset"); throw KagentAuthError.signInFailed },
            performRevoke: { _, _, _ in },
            fetchPrincipal: { _ in XCTFail("No principal to resolve"); throw KagentAuthError.signInFailed },
            now: { now }
        )
        var outcome: Result<Void, Error>?
        let finished = expectation(description: "sign-in finished")
        Task { @MainActor in
            do {
                try await sut.signIn()
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
            finished.fulfill()
        }
        await waitUntil { registration.lookupCount == 1 }
        NotificationCenter.default.post(name: .appDataDidReset, object: nil)
        await waitUntil { !sut.isSignedIn }
        await gate.open()

        // When
        await fulfillment(of: [finished], timeout: 5)

        // Then: the sign-in ends as cancelled, with no error to report and no browser to answer.
        guard case .failure(let error)? = outcome else { return XCTFail("The sign-in did not end") }
        XCTAssertEqual(error as? KagentAuthError, .signInCancelled)
        XCTAssertFalse(sut.isSignedIn)
    }

    func test_signIn_appDataResetWhileThePrincipalLoads_signsBackOutAndEndsAsCancelled() async throws {
        // Given: the browser answered and the server is confirming the user when the reset lands.
        let fixture = try XCTUnwrap(fixture)
        let gate = TestAsyncGate()
        let now = KagentAuthTestFixture.now
        let principalRequested = expectation(description: "server asked for the principal")
        let sut = KagentAuthManager(
            settingsManager: fixture.settings,
            keychainManager: fixture.keychain,
            discovery: StubKagentDiscovery(configuration: KagentAuthTestFixture.oidc),
            authorize: { _ in KagentTokenSet(accessToken: "access-9", refreshToken: "refresh-9", expirationDate: nil) },
            performRevoke: { _, _, _ in },
            fetchPrincipal: { _ in
                principalRequested.fulfill()
                await gate.wait()
                return KagentPrincipal(id: "user-1", label: "joe")
            },
            now: { now }
        )
        var outcome: Result<Void, Error>?
        let finished = expectation(description: "sign-in finished")
        Task { @MainActor in
            do {
                try await sut.signIn()
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
            finished.fulfill()
        }
        await fulfillment(of: [principalRequested], timeout: 5)
        NotificationCenter.default.post(name: .appDataDidReset, object: nil)
        await waitUntil { !sut.isSignedIn }
        keychain.deleteKagentCredentials()
        settings.setKagentOAuthMetadata(nil)
        await gate.open()

        // When
        await fulfillment(of: [finished], timeout: 5)

        // Then: the session the reset removed is not rebuilt from the sign-in that was under way.
        guard case .failure(let error)? = outcome else { return XCTFail("The sign-in did not end") }
        XCTAssertEqual(error as? KagentAuthError, .signInCancelled)
        XCTAssertFalse(sut.isSignedIn)
        XCTAssertNil(keychain.getKagentCredentials())
    }

    func test_signIn_staleSignInEndsAfterLaterSignIn_keepsTheLaterSession() async throws {
        // Given: a sign-in whose user the server is still confirming when the reset lands, and a
        // later sign-in that completes after the reset, before the first one is answered.
        let fixture = try XCTUnwrap(fixture)
        keychain.deleteKagentCredentials()
        let gate = TestAsyncGate()
        let now = KagentAuthTestFixture.now
        let principalRequested = expectation(description: "server asked for the first principal")
        let staleFinished = expectation(description: "stale sign-in finished")
        let principalRequests = RequestCounter()
        var authorizations = 0
        let sut = KagentAuthManager(
            settingsManager: fixture.settings,
            keychainManager: fixture.keychain,
            discovery: StubKagentDiscovery(configuration: KagentAuthTestFixture.oidc),
            authorize: { _ in
                authorizations += 1
                let number = authorizations + 10
                return KagentTokenSet(
                    accessToken: "access-\(number)", refreshToken: "refresh-\(number)", expirationDate: nil
                )
            },
            performRevoke: { _, _, _ in },
            fetchPrincipal: { _ in
                if await principalRequests.next() == 1 {
                    principalRequested.fulfill()
                    await gate.wait()
                    return KagentPrincipal(id: "user-stale", label: "stale")
                }
                return KagentPrincipal(id: "user-2", label: "mary")
            },
            now: { now }
        )
        var staleOutcome: Result<Void, Error>?
        Task { @MainActor in
            do {
                try await sut.signIn()
                staleOutcome = .success(())
            } catch {
                staleOutcome = .failure(error)
            }
            staleFinished.fulfill()
        }
        await fulfillment(of: [principalRequested], timeout: 5)
        NotificationCenter.default.post(name: .appDataDidReset, object: nil)
        await waitUntil { !sut.isSignedIn }
        keychain.deleteKagentCredentials()
        settings.setKagentOAuthMetadata(nil)

        // When: the user signs in again after the reset, and only then does the first answer land.
        try await sut.signIn()
        await gate.open()
        await fulfillment(of: [staleFinished], timeout: 5)

        // Then: the reset did not affect the later sign-in, and the stale one left it alone.
        guard case .failure(let error)? = staleOutcome else { return XCTFail("The stale sign-in did not end") }
        XCTAssertEqual(error as? KagentAuthError, .signInCancelled)
        let credentials = try XCTUnwrap(keychain.getKagentCredentials())
        XCTAssertEqual(credentials.accessToken, "access-12")
        XCTAssertEqual(credentials.principalID, "user-2")
        XCTAssertEqual(sut.principal, KagentPrincipal(id: "user-2", label: "mary"))
    }

    func test_appDataDidReset_clearsInMemorySession() async {
        // Given
        let sut = fixture.makeSUT()
        XCTAssertTrue(sut.isSignedIn)

        // When
        NotificationCenter.default.post(name: .appDataDidReset, object: nil)
        for _ in 0..<20 where sut.isSignedIn { await Task.yield() }

        // Then
        XCTAssertFalse(sut.isSignedIn)
    }

    // MARK: - Private

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not met")
    }

    private func setServerURL(_ value: String) {
        settings.setKagentServerConfiguration(KagentServerConfiguration(
            serverURL: value, issuerURL: "", clientID: "client-1"
        ))
    }
}

// MARK: - RequestCounter

/// Numbers the requests that reach a `@Sendable` closure, which cannot capture a mutable local.
private actor RequestCounter {
    private var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}

// MARK: - GatedKagentClientRegistration

/// Holds the client-ID lookup open until the test opens the gate, as a slow step would.
@MainActor
private final class GatedKagentClientRegistration: KagentClientRegistration {
    private let gate: TestAsyncGate
    private(set) var lookupCount = 0

    init(gate: TestAsyncGate) {
        self.gate = gate
    }

    func clientID(for issuer: URL) async throws -> String {
        lookupCount += 1
        await gate.wait()
        return "client-1"
    }
}

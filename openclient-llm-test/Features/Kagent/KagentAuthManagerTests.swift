//
//  KagentAuthManagerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import AppAuth
import XCTest
@testable import openclient_llm

@MainActor
final class KagentAuthManagerTests: XCTestCase {
    // MARK: - Properties

    private var fixture: KagentAuthTestFixture!
    private var keychain: MockKeychainManager { fixture.keychain }

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        fixture = KagentAuthTestFixture()
    }

    override func tearDown() async throws {
        fixture = nil
        try await super.tearDown()
    }

    // MARK: - Tests — access token

    func test_validAccessToken_unexpired_returnsStoredTokenWithoutRefresh() async throws {
        // Given
        let sut = fixture.makeSUT(performRefresh: { _ in
            XCTFail("An unexpired token must not be refreshed")
            throw URLError(.badServerResponse)
        })

        // When
        let token = try await sut.validAccessToken()

        // Then
        XCTAssertEqual(token, "access-1")
    }

    func test_validAccessToken_withinRefreshSkew_refreshesAndStoresRotatedTokens() async throws {
        // Given
        let now = KagentAuthTestFixture.now
        fixture.now = now.addingTimeInterval(3_540)
        let sut = fixture.makeSUT(performRefresh: { request in
            XCTAssertEqual(request.refreshToken, "refresh-1")
            XCTAssertEqual(request.clientID, "client-1")
            XCTAssertEqual(request.configuration, KagentAuthTestFixture.oidc)
            return KagentAuthTestFixture.refreshedTokens()
        })

        // When
        let token = try await sut.validAccessToken()

        // Then
        XCTAssertEqual(token, "access-2")
        XCTAssertEqual(keychain.getKagentCredentials()?.refreshToken, "refresh-2")
    }

    func test_validAccessToken_concurrentCallers_shareOneRefresh() async throws {
        // Given
        let gate = TestAsyncGate()
        var exchangeCount = 0
        fixture.now = KagentAuthTestFixture.now.addingTimeInterval(3_590)
        let sut = fixture.makeSUT(performRefresh: { _ in
            exchangeCount += 1
            await gate.wait()
            return KagentAuthTestFixture.refreshedTokens()
        })

        // When
        async let first = sut.validAccessToken()
        async let second = sut.validAccessToken()
        await gate.open()
        let tokens = try await [first, second]

        // Then
        XCTAssertEqual(tokens, ["access-2", "access-2"])
        XCTAssertEqual(exchangeCount, 1)
    }

    func test_refresh_afterARotation_usesTheRotatedRefreshToken() async throws {
        // Given: a rotating provider invalidates each refresh token as it is used.
        let now = KagentAuthTestFixture.now
        let clock = KagentTestClock()
        clock.now = now.addingTimeInterval(3_600)
        var usedRefreshTokens: [String] = []
        let fixture = try XCTUnwrap(fixture)
        let sut = KagentAuthManager(
            settingsManager: fixture.settings,
            keychainManager: fixture.keychain,
            discovery: StubKagentDiscovery(configuration: KagentAuthTestFixture.oidc),
            performRefresh: { request in
                usedRefreshTokens.append(request.refreshToken)
                let generation = usedRefreshTokens.count + 1
                return KagentTokenSet(
                    accessToken: "access-\(generation)",
                    refreshToken: "refresh-\(generation)",
                    expirationDate: now.addingTimeInterval(3_600 * Double(generation))
                )
            },
            authorize: { _ in throw KagentAuthError.signInFailed },
            performRevoke: { _, _, _ in },
            fetchPrincipal: { _ in KagentPrincipal(id: "user-1", label: "joe") },
            now: { clock.now }
        )

        // When: the first refresh rotates the tokens, then the new access token nears expiry.
        _ = try await sut.validAccessToken()
        clock.now = now.addingTimeInterval(3_600 + 7_200 - 30)
        let token = try await sut.validAccessToken()

        // Then: the second exchange presents the stored refresh token, never the rotated-out one.
        XCTAssertEqual(usedRefreshTokens, ["refresh-1", "refresh-2"])
        XCTAssertEqual(token, "access-3")
        XCTAssertEqual(keychain.getKagentCredentials()?.refreshToken, "refresh-3")
    }

    func test_accessToken_replacingTokenAlreadyRotated_returnsCurrentWithoutSecondRefresh() async throws {
        // Given
        let keychain = keychain
        let sut = fixture.makeSUT(performRefresh: { _ in
            XCTFail("The token was already replaced")
            throw URLError(.badServerResponse)
        })

        // When
        let token = try await sut.accessToken(replacing: "rotated-away-token")

        // Then
        XCTAssertEqual(token, keychain.getKagentCredentials()?.accessToken)
    }

    func test_validAccessToken_signedOut_throwsSignInRequired() async {
        // Given
        keychain.deleteKagentCredentials()
        let sut = fixture.makeSUT()

        // When / Then
        await fixture.assertThrows(KagentAuthError.signInRequired) { _ = try await sut.validAccessToken() }
    }

    // MARK: - Tests — refresh outcome

    func test_refresh_offline_keepsCredentials() async {
        // Given
        fixture.now = KagentAuthTestFixture.now.addingTimeInterval(3_600)
        let sut = fixture.makeSUT(performRefresh: { _ in throw URLError(.notConnectedToInternet) })

        // When / Then
        await fixture.assertThrows(URLError(.notConnectedToInternet)) { _ = try await sut.validAccessToken() }
        XCTAssertEqual(keychain.getKagentCredentials()?.refreshToken, "refresh-1")
    }

    func test_refresh_invalidGrant_clearsCredentialsAndSession() async {
        // Given
        fixture.now = KagentAuthTestFixture.now.addingTimeInterval(3_600)
        let sut = fixture.makeSUT(performRefresh: { _ in throw KagentAuthError.signInRequired })
        XCTAssertTrue(sut.isSignedIn)

        // When
        await fixture.assertThrows(KagentAuthError.signInRequired) { _ = try await sut.validAccessToken() }

        // Then
        XCTAssertNil(keychain.getKagentCredentials())
        XCTAssertFalse(sut.isSignedIn)
    }

    func test_refresh_withoutRefreshToken_clearsCredentials() async {
        // Given
        keychain.setKagentCredentials(KagentCredentials(
            accessToken: "access-1", refreshToken: nil,
            accessTokenExpirationDate: KagentAuthTestFixture.now.addingTimeInterval(60),
            origin: "https://kagent.test", principalID: nil, principalLabel: nil
        ))
        fixture.now = KagentAuthTestFixture.now.addingTimeInterval(30)
        let sut = fixture.makeSUT()

        // When / Then
        await fixture.assertThrows(KagentAuthError.signInRequired) { _ = try await sut.validAccessToken() }
        XCTAssertNil(keychain.getKagentCredentials())
    }

    func test_refresh_signedOutDuringExchange_doesNotRestoreCredentials() async throws {
        // Given
        let keychain = keychain
        fixture.now = KagentAuthTestFixture.now.addingTimeInterval(3_600)
        let sut = fixture.makeSUT(performRefresh: { _ in
            keychain.deleteKagentCredentials()
            return KagentAuthTestFixture.refreshedTokens()
        })

        // When
        await fixture.assertThrows(KagentAuthError.signInRequired) { _ = try await sut.validAccessToken() }

        // Then
        XCTAssertNil(keychain.getKagentCredentials())
    }

    func test_refresh_missingMetadata_discoversEndpointsAgain() async throws {
        // Given
        fixture.settings.setKagentOAuthMetadata(nil)
        let discovery = StubKagentDiscovery(configuration: KagentAuthTestFixture.oidc)
        fixture.now = KagentAuthTestFixture.now.addingTimeInterval(3_600)
        let sut = fixture.makeSUT(
            performRefresh: { _ in
                KagentTokenSet(accessToken: "access-2", refreshToken: nil, expirationDate: nil)
            },
            discovery: discovery
        )

        // When
        _ = try await sut.validAccessToken()

        // Then
        XCTAssertEqual(discovery.recordedIssuers, [KagentAuthTestFixture.url("https://kagent.test")])
    }

    // MARK: - Tests — AppAuth error mapping

    func test_rejectedGrantError_invalidGrant_isSignInRequired() {
        // Given
        let underlying = NSError(
            domain: OIDOAuthTokenErrorDomain, code: OIDErrorCodeOAuthToken.invalidGrant.rawValue
        )

        // When
        let error = KagentAuthManager.rejectedGrantError(from: underlying)

        // Then
        XCTAssertEqual(error as? KagentAuthError, .signInRequired)
    }

    func test_rejectedGrantError_networkFailure_keepsOriginalError() {
        // Given
        let underlying = URLError(.notConnectedToInternet)

        // When
        let error = KagentAuthManager.rejectedGrantError(from: underlying)

        // Then
        XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
    }
}

// MARK: - KagentTestClock

/// A clock a test moves forward while the manager under test keeps running.
nonisolated final class KagentTestClock: @unchecked Sendable {
    // Safety: `now` is only read or written on the main actor while a test owns the clock.
    var now = Date(timeIntervalSince1970: 1_700_000_000)
}

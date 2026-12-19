//
//  KagentSettingsViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KagentSettingsViewModelTests: XCTestCase {
    // MARK: - Properties

    private var keychain: MockKeychainManager!
    private var settings: MockSettingsManager!
    private static let oidc = KagentOIDCConfiguration(
        issuer: url("https://kagent.test"),
        authorizationEndpoint: url("https://kagent.test/authorize"),
        tokenEndpoint: url("https://kagent.test/token"),
        revocationEndpoint: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeychainManager()
        settings = MockSettingsManager()
        settings.setKagentServerConfiguration(KagentServerConfiguration(
            serverURL: "https://kagent.stump.rocks", issuerURL: "", clientID: "jackfield"
        ))
    }

    override func tearDown() async throws {
        keychain = nil
        settings = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_init_loadsStoredConfiguration() throws {
        // When
        let sut = try makeSUT()

        // Then
        XCTAssertEqual(sut.serverURL, "https://kagent.stump.rocks")
        XCTAssertEqual(sut.clientID, "jackfield")
        XCTAssertEqual(sut.state.isSignedIn, false)
    }

    func test_send_serverURLChanged_persistsConfiguration() throws {
        // Given
        let sut = try makeSUT()

        // When
        sut.send(.serverURLChanged("https://other.test"))

        // Then
        XCTAssertEqual(settings.getKagentServerConfiguration().serverURL, "https://other.test")
        XCTAssertEqual(sut.state.serverURL, "https://other.test")
    }

    func test_send_signInTapped_signsInAndShowsPrincipal() async throws {
        // Given
        let sut = try makeSUT(
            authorize: { _ in
                KagentTokenSet(accessToken: "access-9", refreshToken: "refresh-9", expirationDate: nil)
            }
        )

        // When
        sut.send(.signInTapped)
        await waitUntil { !sut.isWorking }

        // Then
        XCTAssertTrue(sut.state.isSignedIn)
        XCTAssertEqual(sut.state.principalLabel, "joe")
        XCTAssertNil(sut.state.errorMessage)
        XCTAssertEqual(keychain.getKagentCredentials()?.accessToken, "access-9")
    }

    func test_send_signInTapped_cancelled_showsNoError() async throws {
        // Given
        let sut = try makeSUT(authorize: { _ in throw KagentAuthError.signInCancelled })

        // When
        sut.send(.signInTapped)
        await waitUntil { !sut.isWorking }

        // Then
        XCTAssertFalse(sut.state.isSignedIn)
        XCTAssertNil(sut.state.errorMessage)
    }

    func test_send_cancelTapped_duringSignIn_returnsToSignedOutWithoutError() async throws {
        // Given: a sign-in suspended on its authorization flow, as when the browser is open.
        let session = SpyExternalUserAgentSession()
        let sut = try makeSUT(authorize: { _ in
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<KagentTokenSet, Error>) in
                Task { @MainActor in
                    KagentPendingAuthorizationFlows.current["state-cancel"] = .init(
                        session: session,
                        continuation: continuation
                    )
                }
            }
        })
        sut.send(.signInTapped)
        await waitUntil { KagentPendingAuthorizationFlows.current["state-cancel"] != nil }
        XCTAssertTrue(sut.isWorking)

        // When: the user abandons the sign-in and taps Cancel.
        sut.send(.cancelTapped)
        await waitUntil { !sut.isWorking }

        // Then: Settings is back at the signed-out state with no error left behind.
        XCTAssertFalse(sut.state.isSignedIn)
        XCTAssertNil(sut.state.errorMessage)
        XCTAssertEqual(session.failedErrors.count, 1)
        XCTAssertTrue(KagentPendingAuthorizationFlows.current.isEmpty)
    }

    func test_send_cancelTapped_whenIdle_leavesTheSectionUnchanged() async throws {
        // Given: a completed sign-out, so the section is idle and signed out.
        let sut = try makeSUT(authorize: { _ in
            KagentTokenSet(accessToken: "access-9", refreshToken: "refresh-9", expirationDate: nil)
        })
        sut.send(.signInTapped)
        await waitUntil { sut.isSignedIn && !sut.isWorking }
        sut.send(.signOutTapped)
        await waitUntil { !sut.isWorking }
        XCTAssertFalse(sut.state.isSignedIn)

        // When
        sut.send(.cancelTapped)

        // Then: cancelling an idle section is a no-op that leaves Settings signed out.
        XCTAssertFalse(sut.state.isWorking)
        XCTAssertFalse(sut.state.isSignedIn)
        XCTAssertNil(sut.state.errorMessage)
    }

    func test_send_signInTapped_failure_showsLocalizedErrorWithoutTokens() async throws {
        // Given
        let sut = try makeSUT(authorize: { _ in throw KagentAuthError.clientNotConfigured })

        // When
        sut.send(.signInTapped)
        await waitUntil { !sut.isWorking }

        // Then
        XCTAssertFalse(sut.state.isSignedIn)
        XCTAssertEqual(
            sut.state.errorMessage,
            KagentAuthError.clientNotConfigured.localizedDescription
        )
        XCTAssertNil(keychain.getKagentCredentials())
    }

    func test_send_signOutTapped_clearsSession() async throws {
        // Given
        let sut = try makeSUT(
            authorize: { _ in
                KagentTokenSet(accessToken: "access-9", refreshToken: "refresh-9", expirationDate: nil)
            }
        )
        sut.send(.signInTapped)
        await waitUntil { !sut.isWorking && sut.isSignedIn }

        // When
        sut.send(.signOutTapped)
        await waitUntil { !sut.isWorking }

        // Then
        XCTAssertFalse(sut.state.isSignedIn)
        XCTAssertNil(keychain.getKagentCredentials())
    }

    // MARK: - Private

    private static func url(_ value: String) -> URL {
        guard let url = URL(string: value) else { preconditionFailure("Invalid fixture URL \(value)") }
        return url
    }

    private func makeSUT(
        authorize: @escaping KagentAuthManager.Authorizer = { _ in throw KagentAuthError.signInFailed }
    ) throws -> KagentSettingsViewModel {
        let keychain = try XCTUnwrap(keychain)
        let settings = try XCTUnwrap(settings)
        let authManager = KagentAuthManager(
            settingsManager: settings,
            keychainManager: keychain,
            discovery: StubDiscovery(configuration: Self.oidc),
            authorize: authorize,
            performRevoke: { _, _, _ in },
            fetchPrincipal: { _ in KagentPrincipal(id: "user-1", label: "joe") }
        )
        return KagentSettingsViewModel(settingsManager: settings, authManager: authManager)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not met")
    }
}

private struct StubDiscovery: KagentOIDCDiscovering {
    let configuration: KagentOIDCConfiguration

    func discoverConfiguration(issuer: URL) async throws -> KagentOIDCConfiguration {
        configuration
    }
}

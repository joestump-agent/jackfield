//
//  KagentAuthTestFixture.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import AppAuth
import XCTest
@testable import openclient_llm

/// A signed-in kagent session against `https://kagent.test` with scripted sign-in, refresh, and
/// revocation, so no test reaches a provider or the Keychain.
@MainActor
final class KagentAuthTestFixture {
    // MARK: - Properties

    static let now = Date(timeIntervalSince1970: 1_700_000_000)
    /// The origin of the fixture's server, which the stored session is bound to.
    static let origin = "https://kagent.test"
    static let configuration = KagentServerConfiguration(
        serverURL: "https://kagent.test",
        issuerURL: "",
        clientID: "client-1"
    )
    static let oidc = KagentOIDCConfiguration(
        issuer: url("https://kagent.test"),
        authorizationEndpoint: url("https://kagent.test/authorize"),
        tokenEndpoint: url("https://kagent.test/token"),
        revocationEndpoint: url("https://kagent.test/revoke")
    )

    let keychain = MockKeychainManager()
    let settings = MockSettingsManager()
    /// The clock the manager under test sees; tests move it past the token's expiry.
    var now = KagentAuthTestFixture.now

    // MARK: - Init

    init() {
        settings.setKagentServerConfiguration(Self.configuration)
        settings.setKagentOAuthMetadata(KagentOAuthMetadata(
            issuer: Self.oidc.issuer.absoluteString,
            authorizationEndpoint: Self.oidc.authorizationEndpoint.absoluteString,
            tokenEndpoint: Self.oidc.tokenEndpoint.absoluteString,
            revocationEndpoint: Self.oidc.revocationEndpoint?.absoluteString
        ))
        keychain.setKagentCredentials(Self.storedCredentials())
    }

    // MARK: - Public

    static func url(_ value: String) -> URL {
        guard let url = URL(string: value) else { preconditionFailure("Invalid fixture URL \(value)") }
        return url
    }

    static func storedCredentials() -> KagentCredentials {
        KagentCredentials(
            accessToken: "access-1",
            refreshToken: "refresh-1",
            accessTokenExpirationDate: now.addingTimeInterval(3_600),
            origin: "https://kagent.test",
            principalID: "u1",
            principalLabel: "joe"
        )
    }

    static func refreshedTokens() -> KagentTokenSet {
        KagentTokenSet(
            accessToken: "access-2", refreshToken: "refresh-2",
            expirationDate: now.addingTimeInterval(7_200)
        )
    }

    func makeSUT(
        performRefresh: @escaping KagentAuthManager.RefreshPerformer = { _ in
            throw URLError(.notConnectedToInternet)
        },
        authorize: @escaping KagentAuthManager.Authorizer = { _ in throw KagentAuthError.signInFailed },
        performRevoke: @escaping KagentAuthManager.Revoker = { _, _, _ in },
        discovery: (any KagentOIDCDiscovering)? = nil,
        fetchPrincipal: @escaping KagentAuthManager.PrincipalFetcher = { _ in
            KagentPrincipal(id: "user-1", label: "joe")
        },
        now: Date? = nil
    ) -> KagentAuthManager {
        let keychain = keychain
        let now = now ?? self.now
        return KagentAuthManager(
            settingsManager: settings,
            keychainManager: keychain,
            discovery: discovery ?? StubKagentDiscovery(configuration: Self.oidc),
            performRefresh: performRefresh,
            authorize: authorize,
            performRevoke: performRevoke,
            fetchPrincipal: fetchPrincipal,
            now: { now }
        )
    }

    func assertThrows(
        _ expectedError: Error,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected the operation to throw", file: file, line: line)
        } catch let error as KagentAuthError {
            XCTAssertEqual(error, expectedError as? KagentAuthError, file: file, line: line)
        } catch let error as URLError {
            XCTAssertEqual(error.code, (expectedError as? URLError)?.code, file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error)", file: file, line: line)
        }
    }
}

// MARK: - Tokens for the fixture's server

extension KagentAuthManager {
    /// A token for the fixture's server, as a client built for it asks.
    func validAccessToken() async throws -> String {
        try await validAccessToken(for: KagentAuthTestFixture.origin)
    }

    /// A replacement token for the fixture's server, as a client built for it asks.
    func accessToken(replacing rejectedAccessToken: String) async throws -> String {
        try await accessToken(replacing: rejectedAccessToken, for: KagentAuthTestFixture.origin)
    }
}

// MARK: - StubKagentDiscovery

nonisolated final class StubKagentDiscovery: KagentOIDCDiscovering, @unchecked Sendable {
    // Safety: `issuers` is only read or written while holding `lock`.
    private let lock = NSLock()
    private var issuers: [URL] = []
    private let configuration: KagentOIDCConfiguration

    init(configuration: KagentOIDCConfiguration) {
        self.configuration = configuration
    }

    var recordedIssuers: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return issuers
    }

    func discoverConfiguration(issuer: URL) async throws -> KagentOIDCConfiguration {
        record(issuer)
        return configuration
    }

    private func record(_ issuer: URL) {
        lock.lock()
        issuers.append(issuer)
        lock.unlock()
    }
}

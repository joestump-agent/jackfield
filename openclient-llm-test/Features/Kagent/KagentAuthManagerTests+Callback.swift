//
//  KagentAuthManagerTests+Callback.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import AppAuth
import XCTest
@testable import openclient_llm

@MainActor
final class KagentAuthManagerCallbackTests: XCTestCase {
    // MARK: - Properties

    private var fixture: KagentAuthTestFixture!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        fixture = KagentAuthTestFixture()
    }

    // MARK: - Tests

    func test_handleCallbackURL_matchingState_resumesOnlyThatFlow() async throws {
        // Given
        let callback = try XCTUnwrap(URL(string: "jackfield://kagent-oauth-callback?code=abc&state=state-1"))
        let matching = SpyExternalUserAgentSession()
        let other = SpyExternalUserAgentSession()
        let sut = fixture.makeSUT()
        await register(state: "state-1", session: matching, manager: sut)
        await register(state: "state-2", session: other, manager: sut)

        // When
        sut.handleCallbackURL(callback)

        // Then
        XCTAssertEqual(matching.resumedURLs, [callback])
        XCTAssertEqual(other.resumedURLs, [])
        XCTAssertEqual(other.failedErrors.count, 0)
    }

    func test_handleCallbackURL_unknownState_consumesNothing() async throws {
        // Given
        let callback = try XCTUnwrap(URL(string: "jackfield://kagent-oauth-callback?code=abc&state=unknown"))
        let pending = SpyExternalUserAgentSession()
        let sut = fixture.makeSUT()
        await register(state: "state-1", session: pending, manager: sut)

        // When
        sut.handleCallbackURL(callback)

        // Then: the flow stays pending for the real callback.
        XCTAssertEqual(pending.resumedURLs, [])
        XCTAssertEqual(pending.failedErrors.count, 0)
        XCTAssertEqual(Set(sut.pendingAuthorizationFlows.withValue { Array($0.keys) }), ["state-1"])
    }

    func test_handleCallbackURL_withoutState_consumesNothing() async throws {
        // Given
        let callback = try XCTUnwrap(URL(string: "jackfield://kagent-oauth-callback?code=abc"))
        let pending = SpyExternalUserAgentSession()
        let sut = fixture.makeSUT()
        await register(state: "state-1", session: pending, manager: sut)

        // When
        sut.handleCallbackURL(callback)

        // Then
        XCTAssertEqual(pending.resumedURLs, [])
        XCTAssertEqual(Set(sut.pendingAuthorizationFlows.withValue { Array($0.keys) }), ["state-1"])
    }

    func test_handleCallbackURL_callbackCarryingProviderError_resumesTheFlowWithIt() async throws {
        // Given: AppAuth decides whether an `error` response ends the flow as a failure.
        let callback = try XCTUnwrap(
            URL(string: "jackfield://kagent-oauth-callback?error=access_denied&state=state-1")
        )
        let pending = SpyExternalUserAgentSession()
        let sut = fixture.makeSUT()
        await register(state: "state-1", session: pending, manager: sut)

        // When
        sut.handleCallbackURL(callback)

        // Then
        XCTAssertEqual(pending.resumedURLs, [callback])
        XCTAssertEqual(pending.failedErrors.count, 0)
    }

    func test_handleCallbackURL_afterTheFlowCompleted_resumesNothing() async throws {
        // Given: AppAuth removes the flow when its callback runs, as the URL entry point and
        // `HomeViewModel` can both deliver the same callback.
        let callback = try XCTUnwrap(URL(string: "jackfield://kagent-oauth-callback?code=abc&state=state-1"))
        let pending = SpyExternalUserAgentSession()
        let sut = fixture.makeSUT()
        await register(state: "state-1", session: pending, manager: sut)
        let flow = sut.pendingAuthorizationFlows.withValue { $0.removeValue(forKey: "state-1") }
        flow?.continuation.resume(throwing: KagentAuthError.signInCancelled)

        // When
        sut.handleCallbackURL(callback)

        // Then
        XCTAssertEqual(pending.resumedURLs, [])
        XCTAssertTrue(sut.pendingAuthorizationFlows.withValue { $0.isEmpty })
    }

    func test_handleCallbackURL_appAuthRefusesTheCallback_failsTheFlow() async throws {
        // Given: the state matches, but AppAuth rejects the URL as a response to its request
        let callback = try XCTUnwrap(
            URL(string: "jackfield://kagent-oauth-callback/extra?code=abc&state=state-1")
        )
        let pending = SpyExternalUserAgentSession(resumeError: NSError(
            domain: OIDGeneralErrorDomain, code: OIDErrorCode.programCanceledAuthorizationFlow.rawValue
        ))
        let sut = fixture.makeSUT()
        await register(state: "state-1", session: pending, manager: sut)

        // When
        sut.handleCallbackURL(callback)

        // Then: the sign-in waiting on the flow fails instead of staying pending forever.
        XCTAssertEqual(pending.resumedURLs, [])
        XCTAssertEqual(pending.failedErrors.count, 1)
        XCTAssertTrue(sut.pendingAuthorizationFlows.withValue { $0.isEmpty })
    }

    func test_parser_kagentCallbackCannotBeReadAsMCPCallback() throws {
        // Given
        let kagentCallback = try XCTUnwrap(URL(string: "jackfield://kagent-oauth-callback?code=abc&state=state-1"))
        let mcpCallback = try XCTUnwrap(URL(string: "jackfield://oauth-callback?code=abc&state=state-1"))

        // Then: the two flows are told apart by host before either manager sees the URL.
        XCTAssertEqual(
            URLSchemeParser.parse(kagentCallback),
            .kagentOAuthCallback(url: kagentCallback.absoluteString)
        )
        XCTAssertEqual(
            URLSchemeParser.parse(mcpCallback),
            .oauthCallback(url: mcpCallback.absoluteString)
        )
    }

    func test_cancelPendingSignIn_failsEveryPendingFlowWithUserCancellation() async throws {
        // Given: sign-ins waiting on their authorization flows, as when the browser is open.
        let first = SpyExternalUserAgentSession()
        let second = SpyExternalUserAgentSession()
        let sut = fixture.makeSUT()
        await register(state: "state-1", session: first, manager: sut)
        await register(state: "state-2", session: second, manager: sut)

        // When: the user abandons the sign-in and taps Cancel.
        sut.cancelPendingSignIn()

        // Then: every pending flow is failed with a user cancellation, so Settings can return to
        // signed-out instead of waiting on a flow that will never complete.
        XCTAssertEqual(first.failedErrors.count, 1)
        XCTAssertEqual(second.failedErrors.count, 1)
        XCTAssertTrue(sut.pendingAuthorizationFlows.withValue { $0.isEmpty })
        let error = try XCTUnwrap(first.failedErrors.first as? NSError)
        XCTAssertEqual(error.domain, OIDGeneralErrorDomain)
        XCTAssertEqual(error.code, OIDErrorCode.userCanceledAuthorizationFlow.rawValue)
    }

    func test_appDataDidReset_pendingSignIn_resumesItAsCancelled() async throws {
        // Given: a sign-in waiting on its authorization flow, as when the browser is open.
        let pending = SpyExternalUserAgentSession()
        let other = SpyExternalUserAgentSession()
        let suspended = SpyExternalUserAgentSession()
        // Its reset observer is what ends the flows, so it has to stay alive for the reset.
        let sut = fixture.makeSUT()
        XCTAssertTrue(sut.isSignedIn)
        await register(state: "state-1", session: pending, manager: sut)
        await register(state: "state-2", session: other, manager: sut)
        var outcome: Result<Void, Error>?
        let resumed = expectation(description: "sign-in resumed")
        Task { @MainActor in
            do {
                _ = try await withCheckedThrowingContinuation { (continuation: TokenContinuation) in
                    sut.pendingAuthorizationFlows.withValue { $0["state-3"] = .init(session: suspended, continuation: continuation) }
                }
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
            resumed.fulfill()
        }
        await waitUntil { sut.pendingAuthorizationFlows.withValue { $0["state-3"] != nil } }

        // When: the user confirms Reset App Data elsewhere in Settings.
        NotificationCenter.default.post(name: .appDataDidReset, object: nil)
        await waitUntil { sut.pendingAuthorizationFlows.withValue { $0.isEmpty } }

        // Then: the sign-in ends as cancelled instead of staying suspended on a flow that was
        // dropped, and the sessions end as the program's doing, not the user's.
        await fulfillment(of: [resumed], timeout: 2)
        XCTAssertEqual(pending.failedErrors.count, 1)
        XCTAssertEqual(other.failedErrors.count, 1)
        XCTAssertEqual(suspended.failedErrors.count, 1)
        XCTAssertFalse(sut.isSignedIn)
        for error in pending.failedErrors + other.failedErrors + suspended.failedErrors {
            let nsError = error as NSError
            XCTAssertEqual(nsError.domain, OIDGeneralErrorDomain)
            XCTAssertEqual(nsError.code, OIDErrorCode.programCanceledAuthorizationFlow.rawValue)
        }
        guard case .failure(let error)? = outcome else { return XCTFail("The sign-in did not end as cancelled") }
        XCTAssertEqual(error as? KagentAuthError, .signInCancelled)
    }

    // MARK: - Private

    override func tearDown() async throws {
        for flow in KagentPendingAuthorizationFlows.current.values {
            flow.continuation.resume(throwing: KagentAuthError.signInCancelled)
        }
        fixture = nil
        try await super.tearDown()
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not met")
    }

    /// Registers a pending sign-in the way `presentAppAuthAuthorization` does, without opening a browser.
    private func register(state: String, session: SpyExternalUserAgentSession, manager: KagentAuthManager? = nil) async {
        let registered = expectation(description: "flow \(state) registered")
        Task { @MainActor in
            do {
                _ = try await withCheckedThrowingContinuation { (continuation: TokenContinuation) in
                    manager?.pendingAuthorizationFlows.withValue { $0[state] = .init(session: session, continuation: continuation) }
                    registered.fulfill()
                }
            } catch {
                // `tearDown` ends the flow; nothing else is expected of it.
            }
        }
        await fulfillment(of: [registered])
    }
}

private typealias TokenContinuation = CheckedContinuation<AppAuthOIDCTokenSet, Error>

// MARK: - SpyExternalUserAgentSession

/// Records what the manager asks AppAuth to do with a callback; it never opens a browser.
nonisolated final class SpyExternalUserAgentSession: NSObject, OIDExternalUserAgentSession, @unchecked Sendable {
    // Safety: `resumedURLs` and `failedErrors` are only read or written while holding `lock`;
    // `resumeError` is immutable.
    private let resumeError: Error?
    private let lock = NSLock()
    private var resumed: [URL] = []
    private var failed: [Error] = []

    init(resumeError: Error? = nil) {
        self.resumeError = resumeError
        super.init()
    }

    var resumedURLs: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return resumed
    }

    var failedErrors: [Error] {
        lock.lock()
        defer { lock.unlock() }
        return failed
    }

    func resumeExternalUserAgentFlow(_ redirectURL: URL) throws {
        if let resumeError { throw resumeError }
        record(redirectURL)
    }

    @available(iOS, deprecated: 16.0)
    @available(macOS, deprecated: 10.15)
    func resumeExternalUserAgentFlow(with redirectURL: URL) -> Bool {
        record(redirectURL)
        return true
    }

    private func record(_ redirectURL: URL) {
        lock.lock()
        resumed.append(redirectURL)
        lock.unlock()
    }

    func failExternalUserAgentFlowWithError(_ error: Error) {
        lock.lock()
        failed.append(error)
        lock.unlock()
    }

    func cancel() {
        cancel(completion: nil)
    }

    func cancel(completion: (@Sendable () -> Void)?) {
        completion?()
    }
}

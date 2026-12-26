//
//  AppAuthOIDCManagerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 25/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import XCTest
@testable import openclient_llm

@MainActor
final class AppAuthOIDCManagerTests: XCTestCase {
    // MARK: - Authorization flow registration and cancellation

    func test_authorize_beforeSessionAttachment_registersFlowAndRejectsCallback() async throws {
        // Given: the presentation provider runs while the flow still has no session.
        let flows = LockedBox<[String: AppAuthOIDCManager.PendingFlow]>([:])
        let provider = ManualOIDCPresentationProvider()
        let sut = makeManager(provider: provider, flows: flows)
        provider.beforeReturn = { request, _, _ in
            let flow = try XCTUnwrap(flows.withValue { $0.values.first })
            XCTAssertNil(flow.session)

            let redirectURL = try XCTUnwrap(request.redirectURL)
            var components = URLComponents(url: redirectURL, resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "state", value: request.state)]
            let callbackURL = try XCTUnwrap(components?.url)
            XCTAssertFalse(sut.handleCallbackURL(callbackURL))

            // Finish the flow while presentation is still on the stack.
            sut.cancelPendingFlows()
        }
        let task = Task { @MainActor in
            try await sut.authorize(makeRequest())
        }

        // When / Then: cancellation wins before the provider returns its session.
        do {
            _ = try await task.value
            XCTFail("Expected authorization to be cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        let presentation = try XCTUnwrap(provider.presentation(clientID: "client"))
        XCTAssertEqual(presentation.session.failures.count, 1)
        let failure = try XCTUnwrap(presentation.session.failures.first as? NSError)
        XCTAssertEqual(failure.code, OIDErrorCode.userCanceledAuthorizationFlow.rawValue)
        XCTAssertTrue(flows.withValue { $0.isEmpty })
    }

    func test_taskCancellation_beforePresentationReturns_cancelsAndFailsReturnedSession() async throws {
        // Given: cancel from inside the synchronous presentation call, before its session is attached.
        let provider = ManualOIDCPresentationProvider()
        let sut = makeManager(provider: provider)
        let taskBox = LockedBox<Task<AppAuthOIDCTokenSet, Error>?>(nil)
        provider.beforeReturn = { _, _, _ in
            taskBox.withValue { $0?.cancel() }
        }
        let task = Task { @MainActor in
            try await sut.authorize(makeRequest())
        }
        taskBox.withValue { $0 = task }

        // When
        do {
            _ = try await task.value
            XCTFail("Expected authorization to be cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        await drainMainActor()

        // Then: the late-returned session is still failed exactly once.
        let presentation = try XCTUnwrap(provider.presentation(clientID: "client"))
        XCTAssertEqual(presentation.session.failures.count, 1)
        XCTAssertTrue(sut.pendingFlows.withValue { $0.isEmpty })
    }

    func test_cancelPendingFlows_afterSessionAttachment_failsSessionAndContinuation() async throws {
        // Given: a pending presentation whose session has been attached to the registered flow.
        let provider = ManualOIDCPresentationProvider()
        let attached = expectation(description: "Session attached")
        provider.sessionAttachmentExpectation = attached
        let sut = makeManager(provider: provider)
        let task = Task { @MainActor in
            try await sut.authorize(makeRequest())
        }
        await fulfillment(of: [attached], timeout: 1)
        let presentation = try XCTUnwrap(provider.presentation(clientID: "client"))
        XCTAssertNotNil(sut.pendingFlows.withValue { $0.values.first?.session })

        // When
        sut.cancelPendingFlows()

        // Then
        do {
            _ = try await task.value
            XCTFail("Expected authorization to be cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(presentation.session.failures.count, 1)
        let failure = try XCTUnwrap(presentation.session.failures.first as? NSError)
        XCTAssertEqual(failure.code, OIDErrorCode.userCanceledAuthorizationFlow.rawValue)
        XCTAssertTrue(sut.pendingFlows.withValue { $0.isEmpty })
    }

    // MARK: - Callbacks and late completion

    func test_callbackBeforeCancellation_completesFlowWithoutCancellingSession() async throws {
        // Given
        let provider = ManualOIDCPresentationProvider()
        let attached = expectation(description: "Session attached")
        provider.sessionAttachmentExpectation = attached
        let sut = makeManager(provider: provider)
        let task = Task { @MainActor in
            try await sut.authorize(makeRequest())
        }
        await fulfillment(of: [attached], timeout: 1)
        let presentation = try XCTUnwrap(provider.presentation(clientID: "client"))

        // When: deliver a successful callback and await its public result.
        provider.complete(clientID: "client", accessToken: "access-callback")
        let tokens = try await task.value
        sut.cancelPendingFlows()

        // Then: the callback result wins and cancellation has nothing left to fail.
        XCTAssertEqual(tokens.accessToken, "access-callback")
        XCTAssertTrue(presentation.session.failures.isEmpty)
        XCTAssertTrue(sut.pendingFlows.withValue { $0.isEmpty })
    }

    func test_taskCancellationBeforeLateCallback_ignoresLateSuccess() async throws {
        // Given
        let provider = ManualOIDCPresentationProvider()
        let attached = expectation(description: "Session attached")
        provider.sessionAttachmentExpectation = attached
        let sut = makeManager(provider: provider)
        let task = Task { @MainActor in
            try await sut.authorize(makeRequest())
        }
        await fulfillment(of: [attached], timeout: 1)
        let presentation = try XCTUnwrap(provider.presentation(clientID: "client"))

        // When: cancel the attached flow, then open the late completion after cancellation.
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected authorization to be cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        await drainMainActor()
        XCTAssertEqual(presentation.session.failures.count, 1)

        let lateCompletion = TestAsyncGate()
        let lateCallback = Task { @MainActor in
            await lateCompletion.wait()
            provider.complete(clientID: "client", accessToken: "access-late")
        }
        await lateCompletion.open()
        await lateCallback.value
        await drainMainActor()

        // Then: the late callback cannot resume the already-claimed continuation.
        XCTAssertTrue(sut.pendingFlows.withValue { $0.isEmpty })
        XCTAssertEqual(presentation.session.failures.count, 1)
    }

    func test_authorizationCallback_cancellationErrors_areNormalized() async throws {
        // Given: AppAuth reports user cancellation in both of its public error forms.
        let errors: [any Error] = [
            NSError(
                domain: OIDGeneralErrorDomain,
                code: OIDErrorCode.userCanceledAuthorizationFlow.rawValue
            ),
            URLError(.cancelled),
        ]
        for authorizationError in errors {
            let provider = ManualOIDCPresentationProvider()
            let attached = expectation(description: "Session attached")
            provider.sessionAttachmentExpectation = attached
            let sut = makeManager(provider: provider)
            let task = Task { @MainActor in
                try await sut.authorize(makeRequest())
            }
            await fulfillment(of: [attached], timeout: 1)

            // When / Then: the public authorization API exposes CancellationError.
            provider.fail(clientID: "client", error: authorizationError)
            do {
                _ = try await task.value
                XCTFail("Expected authorization to be cancelled")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
            XCTAssertTrue(sut.pendingFlows.withValue { $0.isEmpty })
        }
    }

    // MARK: - Owner-specific cancellation

    func test_cancelPendingFlows_owner_cancelsOnlyMatchingFlow() async throws {
        // Given: two independent flows owned by different credential generations.
        let provider = ManualOIDCPresentationProvider()
        let attached = expectation(description: "Both sessions attached")
        attached.expectedFulfillmentCount = 2
        provider.sessionAttachmentExpectation = attached
        let sut = makeManager(provider: provider)
        let firstOwner = AppAuthOIDCFlowOwner(credentialKey: "credential-a", generation: UUID())
        let secondOwner = AppAuthOIDCFlowOwner(credentialKey: "credential-b", generation: UUID())
        let firstTask = Task { @MainActor in
            try await sut.authorize(makeRequest(clientID: "client-a"), owner: firstOwner)
        }
        let secondTask = Task { @MainActor in
            try await sut.authorize(makeRequest(clientID: "client-b"), owner: secondOwner)
        }
        await fulfillment(of: [attached], timeout: 1)
        let firstPresentation = try XCTUnwrap(provider.presentation(clientID: "client-a"))
        let secondPresentation = try XCTUnwrap(provider.presentation(clientID: "client-b"))

        // When: cancel only the first owner's flow.
        sut.cancelPendingFlows(
            credentialKey: firstOwner.credentialKey,
            generation: firstOwner.generation
        )

        // Then: the other flow remains pending and can still complete successfully.
        do {
            _ = try await firstTask.value
            XCTFail("Expected the first authorization to be cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(firstPresentation.session.failures.count, 1)
        XCTAssertTrue(secondPresentation.session.failures.isEmpty)
        let remainingOwners = sut.pendingFlows.withValue { $0.values.map(\.owner) }
        XCTAssertEqual(remainingOwners, [secondOwner])

        provider.complete(clientID: "client-b", accessToken: "access-second")
        let secondTokens = try await secondTask.value
        XCTAssertEqual(secondTokens.accessToken, "access-second")
        XCTAssertTrue(sut.pendingFlows.withValue { $0.isEmpty })
    }

    // MARK: - Refresh cancellation

    func test_refresh_taskCancelledBeforeStart_throwsCancellationError() async {
        // Given: cancellation is requested before the MainActor task can enter refresh.
        let provider = ManualOIDCPresentationProvider()
        let sut = makeManager(provider: provider)
        let task = Task { @MainActor in
            try await sut.refresh(
                authorizationEndpoint: URL(string: "https://id.example.com/authorize")!,
                tokenEndpoint: URL(string: "https://id.example.com/token")!,
                issuer: URL(string: "https://id.example.com")!,
                clientID: "client",
                refreshToken: "refresh-token"
            )
        }

        // When
        task.cancel()

        // Then
        do {
            _ = try await task.value
            XCTFail("Expected refresh to be cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    // MARK: - Helpers

    private func makeManager(
        provider: ManualOIDCPresentationProvider,
        flows: LockedBox<[String: AppAuthOIDCManager.PendingFlow]>? = nil
    ) -> AppAuthOIDCManager {
        AppAuthOIDCManager(
            redirectURL: URL(string: "https://client.example.com/callback")!,
            errorMapper: TestAppAuthOIDCErrorMapper(),
            presentationProvider: provider,
            pendingFlows: flows ?? LockedBox<[String: AppAuthOIDCManager.PendingFlow]>([:])
        )
    }

    private func makeRequest(clientID: String = "client") -> AppAuthOIDCAuthorizationRequest {
        AppAuthOIDCAuthorizationRequest(
            authorizationEndpoint: URL(string: "https://id.example.com/authorize")!,
            tokenEndpoint: URL(string: "https://id.example.com/token")!,
            issuer: URL(string: "https://id.example.com")!,
            clientID: clientID,
            redirectURL: URL(string: "https://client.example.com/callback")!,
            scopes: ["openid"]
        )
    }

    /// Runs after work already queued on the MainActor, without sleeping or polling.
    private func drainMainActor() async {
        let drained = expectation(description: "MainActor work drained")
        Task { @MainActor in
            drained.fulfill()
        }
        await fulfillment(of: [drained], timeout: 1)
    }
}

// MARK: - Test-local presentation provider

@MainActor
private final class ManualOIDCPresentationProvider: AppAuthOIDCPresentationProviding, @unchecked Sendable {
    typealias BeforeReturn = @MainActor (
        OIDAuthorizationRequest,
        OIDAuthStateAuthorizationCallback,
        StubOIDCFlowSession
    ) throws -> Void

    private struct Presentation {
        let request: OIDAuthorizationRequest
        let callback: OIDAuthStateAuthorizationCallback
        let session: StubOIDCFlowSession
    }

    var beforeReturn: BeforeReturn?
    var sessionAttachmentExpectation: XCTestExpectation?
    private var presentations: [Presentation] = []

    func presentAuthorizationRequest(
        _ request: OIDAuthorizationRequest,
        callback: @escaping OIDAuthStateAuthorizationCallback
    ) throws -> any OIDExternalUserAgentSession {
        let session = StubOIDCFlowSession()
        presentations.append(Presentation(request: request, callback: callback, session: session))
        try beforeReturn?(request, callback, session)

        if let sessionAttachmentExpectation {
            let expectation = sessionAttachmentExpectation
            // The authorization task continues synchronously to session attachment and then
            // suspends before this previously queued MainActor task gets a chance to run.
            Task { @MainActor in
                expectation.fulfill()
            }
        }
        return session
    }

    func presentation(clientID: String) -> (request: OIDAuthorizationRequest,
                                            callback: OIDAuthStateAuthorizationCallback,
                                            session: StubOIDCFlowSession)? {
        guard let presentation = presentations.first(where: { $0.request.clientID == clientID }) else {
            return nil
        }
        return (presentation.request, presentation.callback, presentation.session)
    }

    func fail(clientID: String, error: any Error) {
        guard let presentation = presentations.first(where: { $0.request.clientID == clientID }) else {
            XCTFail("No presentation for client \(clientID)")
            return
        }
        presentation.callback(nil, error)
    }

    func complete(clientID: String, accessToken: String) {
        guard let presentation = presentations.first(where: { $0.request.clientID == clientID }) else {
            XCTFail("No presentation for client \(clientID)")
            return
        }
        let request = presentation.request
        let tokenRequest = OIDTokenRequest(
            configuration: request.configuration,
            grantType: OIDGrantTypeAuthorizationCode,
            authorizationCode: "auth-code",
            redirectURL: request.redirectURL,
            clientID: request.clientID,
            clientSecret: nil,
            scopes: nil,
            refreshToken: nil,
            codeVerifier: nil,
            additionalParameters: nil
        )
        let tokenResponse = OIDTokenResponse(request: tokenRequest, parameters: [
            "access_token": accessToken as NSString,
            "refresh_token": "refresh-token" as NSString,
            "expires_in": NSNumber(value: 3600),
            "token_type": "Bearer" as NSString,
        ])
        let authResponse = OIDAuthorizationResponse(request: request, parameters: [
            "code": "auth-code" as NSString,
            "state": (request.state ?? "state") as NSString,
        ])
        let authState = OIDAuthState(authorizationResponse: authResponse, tokenResponse: tokenResponse)
        presentation.callback(authState, nil)
    }
}

// MARK: - Error mapper

private struct TestAppAuthOIDCErrorMapper: AppAuthOIDCErrorMapper {
    @MainActor func authorizationError(from error: Error?) -> Error {
        error ?? URLError(.unknown)
    }

    @MainActor func refreshError(from error: Error?) -> Error {
        error ?? URLError(.unknown)
    }
}

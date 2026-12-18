//
//  KagentAPIClientTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
import XCTest
@testable import openclient_llm

@MainActor
final class KagentAPIClientTests: XCTestCase {
    // MARK: - Properties

    private let provider = MockKagentTokenProvider(validToken: "access-1")
    private let listAgentsPath = "https://kagent.test/api/kagent.api.v1.AgentService/ListAgents"

    // MARK: - URL construction

    func test_init_serverURLHasTrailingSlashOrPastedAPISuffix_buildsRPCUnderAPI() async throws {
        // Given
        let pasted = [
            "https://kagent.test/",
            "https://kagent.test/api",
            "https://kagent.test/api/",
            "https://kagent.test/api//",
            "https://kagent.test/api?x=1",
            "  https://kagent.test  "
        ]

        for serverURL in pasted {
            let http = MockKagentHTTPClient([{ _ in
                MockKagentHTTPClient.grpcWebOK(KagentTransportFixtures.agentsResponse())
            }])

            // When
            let client = try KagentAPIClient(serverURL: serverURL, tokenProvider: provider, httpClient: http)
            _ = try await client.listAgents()

            // Then
            XCTAssertEqual(http.recordedRequests.first?.url.absoluteString, listAgentsPath, "\(serverURL)")
            XCTAssertEqual(client.baseURL.absoluteString, "https://kagent.test", "\(serverURL)")
        }
    }

    func test_init_serverURLHasAPathPrefix_keepsItBeforeAPI() async throws {
        // Given
        let http = answering(KagentTransportFixtures.agentsResponse())

        // When
        let client = try KagentAPIClient(
            serverURL: "https://kagent.test:8443/tenant", tokenProvider: provider, httpClient: http
        )
        _ = try await client.listAgents()

        // Then
        XCTAssertEqual(
            http.recordedRequests.first?.url.absoluteString,
            "https://kagent.test:8443/tenant/api/kagent.api.v1.AgentService/ListAgents"
        )
    }

    func test_init_serverURLEmptyOrNotAWebURL_throwsInvalidConfiguration() {
        // Then
        XCTAssertThrowsError(try KagentAPIClient(serverURL: "   ", tokenProvider: provider)) { error in
            XCTAssertEqual(error as? KagentError, .invalidConfiguration(.missingServerURL))
        }
        for serverURL in ["kagent.test", "ftp://kagent.test", "https://"] {
            XCTAssertThrowsError(try KagentAPIClient(serverURL: serverURL, tokenProvider: provider)) { error in
                XCTAssertEqual(error as? KagentError, .invalidConfiguration(.invalidServerURL), "\(serverURL)")
            }
        }
    }

    // MARK: - Call metadata

    func test_unaryCall_sendsBearerTimeoutAndGRPCWebMetadata() async throws {
        // Given
        let http = answering(KagentTransportFixtures.agentsResponse())
        let client = try KagentAPIClient(
            serverURL: KagentTransportFixtures.serverURL, tokenProvider: provider, httpClient: http
        )

        // When
        _ = try await client.listAgents()

        // Then
        let headers = try XCTUnwrap(http.recordedRequests.first).headers
        XCTAssertEqual(headers["authorization"], ["Bearer access-1"])
        XCTAssertEqual(headers["grpc-timeout"], ["30000m"])
        XCTAssertEqual(headers["content-type"], ["application/grpc-web+proto"])
    }

    // MARK: - GetCurrentUser

    func test_currentUser_serverAnswersClaims_returnsPrincipal() async throws {
        // Given
        let client = try makeClient(responses: [{ _ in MockKagentHTTPClient.grpcWebOK(Self.claimsResponse()) }])

        // When
        let user = try await client.currentUser()

        // Then
        XCTAssertEqual(user, KagentUser(id: "user-1", label: "joe"))
    }

    func test_currentUser_signedOut_throwsSignedOutAndSendsNothing() async throws {
        // Given
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.claimsResponse()) }])
        let client = try makeClient(http: http, tokenProvider: MockKagentTokenProvider())

        // When / Then
        await assertThrows(.invalidConfiguration(.signedOut)) { _ = try await client.currentUser() }
        XCTAssertTrue(http.recordedRequests.isEmpty)
    }

    func test_currentUser_tokenUnavailableForAnotherReason_throwsUnavailableAndSendsNothing() async throws {
        // Given
        let tokenProvider = MockKagentTokenProvider()
        tokenProvider.error = URLError(.cannotLoadFromNetwork)
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.claimsResponse()) }])
        let client = try makeClient(http: http, tokenProvider: tokenProvider)

        // When / Then
        await assertThrows(.unavailable) { _ = try await client.currentUser() }
        XCTAssertTrue(http.recordedRequests.isEmpty)
    }

    func test_init_refusedTokenFailure_isUnavailableUnlessSignedOut() {
        XCTAssertEqual(
            KagentError(
                connectError: ConnectError(
                    code: .unavailable, message: nil, exception: URLError(.notConnectedToInternet)
                ),
                responseCode: .ok
            ),
            .unavailable
        )
        XCTAssertEqual(
            KagentError(
                connectError: ConnectError(code: .ok, message: nil, exception: KagentAuthError.clientNotConfigured),
                responseCode: .ok
            ),
            .unavailable
        )
        XCTAssertEqual(
            KagentError(
                connectError: ConnectError(
                    code: .unauthenticated, message: nil, exception: KagentAuthError.signInRequired
                ),
                responseCode: .ok
            ),
            .invalidConfiguration(.signedOut)
        )
    }

    // MARK: - Error mapping

    /// A proxy or gateway answers with an HTTP status: 401 from Pocket ID, 503 from a gateway.
    /// Connect maps those to codes its own way, so an HTTP 404 is not a missing item.
    func test_unaryCall_serverRejectsWithHTTPStatus_mapsItToAKagentError() async throws {
        // Given
        let cases: [(status: Int, expected: KagentError)] = [
            (401, .unauthenticated),
            (403, .permissionDenied),
            (429, .unavailable),
            (502, .unavailable),
            (503, .unavailable),
            (504, .unavailable),
            (404, .unknown(code: .unimplemented)),
            (500, .unknown(code: .unknown))
        ]

        for testCase in cases {
            let http = MockKagentHTTPClient([{ _ in
                MockKagentHTTPClient.response(status: testCase.status, message: Data("secret".utf8))
            }])
            let client = try makeClient(http: http)

            // When / Then
            await assertThrows(testCase.expected, "\(testCase.status)") { _ = try await client.listAgents() }
            // The token was rejected and could not be refreshed, so the call was not sent twice.
            XCTAssertEqual(http.recordedRequests.count, 1, "\(testCase.status)")
        }
    }

    /// kagent reports its own failures in gRPC-Web trailers, as a status the RPC chooses.
    func test_unaryCall_trailersReportAStatus_mapsItToAKagentErrorWithoutTheServerDetail() async throws {
        // Given
        let cases: [(status: Int32, expected: KagentError)] = [
            (1, .cancelled),
            (4, .deadlineExceeded),
            (5, .notFound),
            (7, .permissionDenied),
            (8, .unknown(code: .resourceExhausted)),
            (9, .failedPrecondition),
            (12, .unknown(code: .unimplemented)),
            (14, .unavailable),
            (16, .unauthenticated)
        ]

        for testCase in cases {
            let client = try makeClient(responses: [{ _ in
                KagentTransportFixtures.grpcWebFailure(status: testCase.status, message: "secret detail")
            }])

            // When / Then
            await assertThrows(testCase.expected, "\(testCase.status)") { _ = try await client.listAgents() }
        }
    }

    func test_unaryCall_bodyIsCutInsideAFrame_failsInsteadOfCrashing() async throws {
        // Given: a trailers frame missing its last bytes, and a body that is not gRPC-Web at all
        let truncated = KagentTransportFixtures.grpcWebWithTruncatedTrailers(
            KagentTransportFixtures.agentsResponse([KagentTransportFixtures.agent()])
        )
        let notGRPCWeb = MockKagentHTTPClient.response(status: 200, message: Data("<html>secret</html>".utf8))

        for response in [truncated, notGRPCWeb] {
            let client = try makeClient(responses: [{ _ in response }])

            // When / Then
            await assertThrows(.unknown(code: .unknown)) { _ = try await client.listAgents() }
        }
    }

    func test_unaryCall_transportFailsAfterTheStatusLine_throwsUnavailable() async throws {
        // Given
        let dropped = HTTPResponse(
            code: .ok,
            headers: ["content-type": ["application/grpc-web+proto"]],
            message: nil,
            trailers: [:],
            error: URLError(.networkConnectionLost),
            tracingInfo: nil
        )
        let client = try makeClient(responses: [{ _ in dropped }])

        // When / Then
        await assertThrows(.unavailable) { _ = try await client.listAgents() }
    }

    func test_isWhole_onlyForABodyWithEveryFrameComplete() {
        // Then
        XCTAssertTrue(KagentWholeBodyHTTPClient.isWhole(nil))
        XCTAssertTrue(KagentWholeBodyHTTPClient.isWhole(Data()))
        XCTAssertTrue(KagentWholeBodyHTTPClient.isWhole(MockKagentHTTPClient.grpcWebOK(Self.claimsResponse()).message))
        XCTAssertFalse(KagentWholeBodyHTTPClient.isWhole(Data([0x00, 0x00])))
        var whole = MockKagentHTTPClient.grpcWebOK(Self.claimsResponse()).message ?? Data()
        whole.removeLast()
        XCTAssertFalse(KagentWholeBodyHTTPClient.isWhole(whole))
    }

    func test_wholeBodyResponse_failureStatusPassesThroughUnchanged() {
        // Given
        let response = MockKagentHTTPClient.response(status: 503)

        // When
        let passedThrough = KagentWholeBodyHTTPClient.wholeBodyResponse(response)

        // Then
        XCTAssertEqual(passedThrough.code, .unavailable)
        XCTAssertEqual((passedThrough.error as? ConnectError)?.code, .unavailable)
    }

    func test_errorDescription_neverContainsAServerPayload() {
        // Given
        let errors: [KagentError] = [
            .unauthenticated, .permissionDenied, .notFound, .failedPrecondition, .unavailable, .deadlineExceeded,
            .cancelled, .invalidResponse, .unknown(code: .internalError),
            .sendNotAccepted(retryAfter: nil), .sendNotAccepted(retryAfter: 0.1),
            .invalidConfiguration(.missingServerURL), .invalidConfiguration(.invalidServerURL),
            .invalidConfiguration(.signedOut)
        ]

        // Then
        for error in errors {
            XCTAssertFalse(error.localizedDescription.contains("secret"), "\(error)")
            XCTAssertFalse(error.localizedDescription.isEmpty, "\(error)")
        }
    }

    func test_isRetryable_forTransientFailuresAndRefusedSends() {
        XCTAssertTrue(KagentError.unavailable.isRetryable)
        XCTAssertTrue(KagentError.deadlineExceeded.isRetryable)
        XCTAssertTrue(KagentError.sendNotAccepted(retryAfter: nil).isRetryable)
        XCTAssertFalse(KagentError.unauthenticated.isRetryable)
        XCTAssertFalse(KagentError.notFound.isRetryable)
        XCTAssertFalse(KagentError.invalidResponse.isRetryable)
    }

    // MARK: - Stream errors

    func test_init_streamCode_mapsAFailedEndAndIgnoresACleanOne() {
        XCTAssertEqual(KagentError(streamCode: .unavailable, error: nil), .unavailable)
        XCTAssertEqual(KagentError(streamCode: .canceled, error: nil), .cancelled)
        // A server rejection carries no cause; a refused stream carries the token failure.
        XCTAssertEqual(
            KagentError(streamCode: .unauthenticated, error: ConnectError(code: .unauthenticated, message: "rejected")),
            .unauthenticated
        )
        XCTAssertEqual(
            KagentError(
                streamCode: .unauthenticated,
                error: ConnectError(code: .unauthenticated, message: nil, exception: KagentAuthError.signInRequired)
            ),
            .invalidConfiguration(.signedOut)
        )
        XCTAssertNil(KagentError(streamCode: .ok, error: nil))
    }

    // MARK: - Cancellation and timeout

    func test_unaryCall_taskIsCancelled_throwsCancelled() async throws {
        // Given
        let http = PendingKagentHTTPClient()
        let client = try KagentAPIClient(
            serverURL: KagentTransportFixtures.serverURL, tokenProvider: provider, httpClient: http
        )
        let task = Task { try await client.listAgents() }
        await http.waitForRequest()

        // When
        task.cancel()

        // Then
        await assertTaskFailure(.cancelled, of: task)
    }

    func test_unaryCall_exceedsTheTimeout_throwsDeadlineExceeded() async throws {
        // Given
        let http = PendingKagentHTTPClient()
        let client = try makeClient(http: http, timeout: 0.05)

        // When
        let task = Task { try await client.listAgents() }
        await http.waitForRequest()

        // Then
        await assertTaskFailure(.deadlineExceeded, of: task)
    }

    // MARK: - Private

    private func makeClient(
        http: (any HTTPClientInterface)? = nil,
        tokenProvider: (any KagentAccessTokenProvider)? = nil,
        timeout: TimeInterval? = KagentConnectClientFactory.timeout,
        responses: [MockKagentHTTPClient.Responder] = []
    ) throws -> KagentAPIClient {
        KagentAPIClient(
            baseURL: KagentAuthTestFixture.url(KagentTransportFixtures.serverURL),
            client: KagentTransportFixtures.makeClient(
                httpClient: http ?? MockKagentHTTPClient(responses),
                tokenProvider: tokenProvider ?? provider,
                timeout: timeout
            )
        )
    }

    /// A double that answers every unary call with one successful message.
    private func answering(_ response: some Message) -> MockKagentHTTPClient {
        MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(response) }])
    }

    private func assertThrows(
        _ expectedError: KagentError,
        _ context: String = "",
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected the operation to throw \(expectedError) \(context)", file: file, line: line)
        } catch let error as KagentError {
            XCTAssertEqual(error, expectedError, context, file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error) \(context)", file: file, line: line)
        }
    }

    private func assertTaskFailure(
        _ expectedError: KagentError,
        of task: Task<Kagent_Api_V1_ListAgentsResponse, Error>,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        switch await task.result {
        case .success:
            XCTFail("Expected the operation to throw \(expectedError)", file: file, line: line)
        case .failure(let error):
            XCTAssertEqual(error as? KagentError, expectedError, file: file, line: line)
        }
    }

    nonisolated private static func claimsResponse() -> Kagent_Api_V1_GetCurrentUserResponse {
        var response = Kagent_Api_V1_GetCurrentUserResponse()
        response.claims.fields = [
            "sub": KagentTransportFixtures.text("user-1"),
            "preferred_username": KagentTransportFixtures.text("joe")
        ]
        return response
    }
}

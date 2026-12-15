//
//  KagentAuthInterceptorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import SwiftProtobuf
import XCTest
@testable import openclient_llm

@MainActor
final class KagentAuthInterceptorTests: XCTestCase {
    // MARK: - Tests

    func test_unaryCall_addsBearerMetadataUnderAPIPath() async throws {
        // Given
        let provider = MockKagentTokenProvider(validToken: "access-1")
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }])
        let client = makeClient(http: http, provider: provider)

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(response.code, Connect.Code.ok)
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.url.absoluteString, "https://kagent.test/api/kagent.api.v1.SystemService/GetCurrentUser")
        XCTAssertEqual(request.headers["authorization"], ["Bearer access-1"])
        XCTAssertEqual(provider.replacedTokens, [])
    }

    func test_unaryCall_rejectedOnce_refreshesAndResendsWithNewToken() async throws {
        // Given
        let provider = MockKagentTokenProvider(validToken: "stale", replacementToken: "fresh")
        let http = MockKagentHTTPClient([
            { _ in MockKagentHTTPClient.response(status: 401) },
            { _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }
        ])
        let client = makeClient(http: http, provider: provider)

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(response.code, Connect.Code.ok)
        guard case .success(let message) = response.result else {
            return XCTFail("Expected the retried call to succeed")
        }
        XCTAssertEqual(message.claims.fields["sub"]?.stringValue, "user-1")
        XCTAssertEqual(provider.replacedTokens, ["stale"])
        let requests = http.recordedRequests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].headers["authorization"], ["Bearer stale"])
        XCTAssertEqual(requests[1].headers["authorization"], ["Bearer fresh"])
    }

    func test_unaryCall_rejectedTwice_refreshesOnceAndReportsUnauthenticated() async {
        // Given
        let provider = MockKagentTokenProvider(validToken: "stale", replacementToken: "fresh")
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.response(status: 401) }])
        let client = makeClient(http: http, provider: provider)

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(response.code, Connect.Code.unauthenticated)
        XCTAssertEqual(provider.replacedTokens.count, 1)
        XCTAssertEqual(http.recordedRequests.count, 2)
    }

    func test_unaryCall_refreshFails_reportsOriginalRejectionWithoutResending() async {
        // Given
        let provider = MockKagentTokenProvider(validToken: "stale")
        provider.replacementToken = nil
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.response(status: 401) }])
        let client = makeClient(http: http, provider: provider)

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(response.code, Connect.Code.unauthenticated)
        XCTAssertEqual(http.recordedRequests.count, 1)
    }

    func test_unaryCall_refreshFailsOffline_refusesAsTransientWithoutSending() async {
        // Given: the session is kept but no valid token can be produced right now
        let provider = MockKagentTokenProvider()
        provider.error = URLError(.notConnectedToInternet)
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }])
        let client = makeClient(http: http, provider: provider)

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then: the refusal is retryable, not a request to sign in again
        XCTAssertEqual(response.code, .ok)
        XCTAssertEqual(response.error?.code, .unavailable)
        XCTAssertTrue(http.recordedRequests.isEmpty)
    }

    func test_unaryCall_signedOut_sendsNothing() async {
        // Given
        let provider = MockKagentTokenProvider()
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }])
        let client = makeClient(http: http, provider: provider)

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        // Connect reports an interceptor refusal with `code == .ok` and the error in `result`.
        XCTAssertEqual(response.code, .ok)
        XCTAssertEqual(response.error?.code, .unauthenticated)
        XCTAssertTrue(http.recordedRequests.isEmpty)
    }

    // MARK: - Tests - origin binding

    func test_unaryCall_clientBuiltForAnotherOrigin_sendsNoTokenAndNoRequest() async {
        // Given
        let provider = MockKagentTokenProvider(validToken: "access-1")
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }])
        let client = makeClient(
            http: http,
            provider: provider,
            host: "https://other.test/api"
        )

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(response.code, .ok)
        XCTAssertEqual(response.error?.code, .unauthenticated)
        XCTAssertTrue(http.recordedRequests.isEmpty)
        XCTAssertEqual(provider.validAccessTokenCallCount, 0)
    }

    func test_unaryCall_sameOriginDifferentPort_sendsNoTokenAndNoRequest() async {
        // Given
        let provider = MockKagentTokenProvider(validToken: "access-1")
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }])
        let client = makeClient(
            http: http,
            provider: provider,
            host: "https://kagent.test:8443/api"
        )

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(response.error?.code, .unauthenticated)
        XCTAssertTrue(http.recordedRequests.isEmpty)
    }

    func test_unaryCall_sameOriginDefaultPort_sendsToken() async throws {
        // Given
        let provider = MockKagentTokenProvider(validToken: "access-1")
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }])
        let client = makeClient(http: http, provider: provider)

        // When
        _ = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.headers["authorization"], ["Bearer access-1"])
    }

    func test_unaryCall_rejectedOnce_asksForBothTokensByItsOwnOrigin() async {
        // Given
        let provider = MockKagentTokenProvider(validToken: "stale", replacementToken: "fresh")
        let http = MockKagentHTTPClient([
            { _ in MockKagentHTTPClient.response(status: 401) },
            { _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }
        ])
        let client = makeClient(http: http, provider: provider)

        // When
        _ = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(provider.requestedOrigins, ["https://kagent.test", "https://kagent.test"])
    }

    func test_unaryCall_clientBuiltForThePreviousServer_getsNoTokenFromTheSession() async {
        // Given: a session for kagent.test, and a client built while the server was previous.test
        let fixture = KagentAuthTestFixture()
        let manager = fixture.makeSUT()
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }])
        let client = makeClient(
            http: http, provider: manager, host: "https://previous.test/api", allowedOrigin: "https://previous.test"
        )

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then: nothing is sent, and the session for the configured server is untouched
        XCTAssertEqual(response.error?.code, .unauthenticated)
        XCTAssertTrue(http.recordedRequests.isEmpty)
        XCTAssertTrue(manager.isSignedIn)
    }

    // MARK: - Tests - Connect behaviour the retry relies on

    func test_unaryCall_unauthenticatedInGRPCTrailers_refreshesAndResends() async throws {
        // Given: HTTP 200 whose gRPC-Web trailer carries grpc-status 16 (UNAUTHENTICATED)
        let provider = MockKagentTokenProvider(validToken: "stale", replacementToken: "fresh")
        let http = MockKagentHTTPClient([
            { _ in MockKagentHTTPClient.grpcWebTrailers(status: "16") },
            { _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }
        ])
        let client = makeClient(http: http, provider: provider)

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(response.code, .ok)
        guard case .success = response.result else {
            return XCTFail("Expected the retried call to succeed")
        }
        XCTAssertEqual(provider.replacedTokens, ["stale"])
        let requests = http.recordedRequests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[1].headers["authorization"], ["Bearer fresh"])
    }

    func test_unaryCall_unauthenticatedInGRPCTrailersTwice_reportsUnauthenticatedAfterOneRefresh() async {
        // Given
        let provider = MockKagentTokenProvider(validToken: "stale", replacementToken: "fresh")
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebTrailers(status: "16") }])
        let client = makeClient(http: http, provider: provider)

        // When
        let response = await client.getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())

        // Then
        XCTAssertEqual(response.code, .unauthenticated)
        XCTAssertEqual(provider.replacedTokens.count, 1)
        XCTAssertEqual(http.recordedRequests.count, 2)
    }

    // MARK: - Tests - stream

    func test_handleStreamStart_boundOrigin_addsBearerMetadata() async {
        // Given
        let provider = MockKagentTokenProvider(validToken: "access-1")
        let interceptor = KagentAuthInterceptor(tokenProvider: provider, allowedOrigin: "https://kagent.test")
        let proceeded = expectation(description: "stream request proceeds")

        // When
        interceptor.handleStreamStart(Self.streamRequest()) { result in
            // Then
            guard case .success(let intercepted) = result else { return XCTFail("Expected the stream to proceed") }
            XCTAssertEqual(intercepted.headers["authorization"], ["Bearer access-1"])
            proceeded.fulfill()
        }

        await fulfillment(of: [proceeded], timeout: 5)
        XCTAssertEqual(provider.requestedOrigins, ["https://kagent.test"])
    }

    func test_handleStreamStart_anotherOrigin_refusesWithoutAskingForAToken() async {
        // Given
        let provider = MockKagentTokenProvider(validToken: "access-1")
        let interceptor = KagentAuthInterceptor(tokenProvider: provider, allowedOrigin: "https://kagent.test")
        let proceeded = expectation(description: "stream request is refused")

        // When
        interceptor.handleStreamStart(Self.streamRequest("https://other.test/api/a2a/SendStreamingMessage")) { result in
            // Then
            guard case .failure(let error) = result else { return XCTFail("Expected the stream to be refused") }
            XCTAssertEqual(error.code, .unauthenticated)
            proceeded.fulfill()
        }

        await fulfillment(of: [proceeded], timeout: 5)
        XCTAssertEqual(provider.validAccessTokenCallCount, 0)
    }

    // MARK: - Private

    private static func streamRequest(
        _ url: String = "https://kagent.test/api/a2a/SendStreamingMessage"
    ) -> HTTPRequest<Void> {
        HTTPRequest<Void>(
            url: KagentAuthTestFixture.url(url),
            headers: [:],
            message: (),
            method: .post,
            trailers: [:],
            idempotencyLevel: .unknown
        )
    }

    private func makeClient(
        http: some HTTPClientInterface,
        provider: some KagentAccessTokenProvider,
        host: String = "https://kagent.test/api",
        allowedOrigin: String = "https://kagent.test"
    ) -> Kagent_Api_V1_SystemServiceClient {
        Kagent_Api_V1_SystemServiceClient(client: ProtocolClient(
            httpClient: http,
            config: ProtocolClientConfig(
                host: host,
                networkProtocol: .grpcWeb,
                codec: ProtoCodec(),
                interceptors: [KagentAuthInterceptor.factory(
                    tokenProvider: provider, allowedOrigin: allowedOrigin
                )]
            )
        ))
    }

    nonisolated private static func principalResponse() -> Kagent_Api_V1_GetCurrentUserResponse {
        var response = Kagent_Api_V1_GetCurrentUserResponse()
        var subject = Google_Protobuf_Value()
        subject.stringValue = "user-1"
        response.claims.fields["sub"] = subject
        return response
    }
}

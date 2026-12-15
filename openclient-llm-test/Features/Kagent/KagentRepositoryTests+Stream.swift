//
//  KagentRepositoryTests+Stream.swift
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

/// Streaming one A2A turn through `ConnectKagentRepository`.
@MainActor
final class KagentRepositoryStreamTests: XCTestCase {
    // MARK: - Properties

    private let provider = MockKagentTokenProvider(validToken: "access-1")

    // MARK: - Streaming a turn

    func test_streamTurn_sendsAUserMessageForTheSession_andYieldsTheRawResponses() async throws {
        // Given
        let http = MockKagentStreamHTTPClient(
            responses: [Self.streamUpdate(text: "Hel"), Self.streamUpdate(text: "lo")]
        )
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.streamTurn(sessionID: "s-1", agentID: "kagent/coder", text: "Hello")
        var results: [StreamResult<Lf_A2a_V1_StreamResponse>] = []
        for await result in turn.responses {
            results.append(result)
        }

        // Then
        XCTAssertEqual(results.count, 4)
        guard case .headers = results[0], case .complete(let code, let error, _) = results[3] else {
            return XCTFail("Expected headers, two messages and a clean end")
        }
        XCTAssertEqual(code, .ok)
        XCTAssertNil(error)
        XCTAssertEqual(results[1].messageValue?.message.parts.first?.text, "Hel")
        XCTAssertEqual(results[2].messageValue?.message.parts.first?.text, "lo")

        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.url.absoluteString, "https://kagent.test/api/lf.a2a.v1.A2AService/SendStreamingMessage")
        XCTAssertEqual(request.headers["authorization"], ["Bearer access-1"])
        XCTAssertEqual(request.headers["a2a-version"], ["1.0"])
        // A turn has no client-side timeout.
        XCTAssertNil(request.headers["grpc-timeout"])
        let sent = try Lf_A2a_V1_SendMessageRequest(serializedBytes: http.recordedFrames[0].dropFirst(5))
        XCTAssertEqual(sent.tenant, "kagent/coder")
        XCTAssertEqual(sent.message.contextID, "s-1")
        XCTAssertEqual(sent.message.role, .user)
        XCTAssertEqual(sent.message.parts.map(\.text), ["Hello"])
        XCTAssertEqual(UUID(uuidString: sent.message.messageID)?.uuidString, sent.message.messageID)
    }

    func test_streamTurn_cancel_closesTheClientStream() async throws {
        // Given
        let http = MockKagentStreamHTTPClient()
        let repository = try makeRepository(http: http)
        let turn = try await repository.streamTurn(sessionID: "s-1", agentID: "kagent/coder", text: "Hello")
        for await _ in turn.responses {}

        // When
        turn.cancel()

        // Then
        XCTAssertEqual(http.recordedCancelCount, 1)
    }

    func test_streamTurn_streamIsCutMidMessage_keepsTheEarlierMessagesAndEndsUnavailable() async throws {
        // Given
        let http = MockKagentStreamHTTPClient(
            frames: [
                MockKagentStreamHTTPClient.frame(for: Self.streamUpdate(text: "Hel")),
                MockKagentStreamHTTPClient.truncatedFrame(for: Self.streamUpdate(text: "lo"))
            ],
            closeCode: .unavailable
        )
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.streamTurn(sessionID: "s-1", agentID: "kagent/coder", text: "Hello")
        var results: [StreamResult<Lf_A2a_V1_StreamResponse>] = []
        for await result in turn.responses {
            results.append(result)
        }

        // Then
        let messages = results.compactMap(\.messageValue)
        XCTAssertEqual(messages.map(\.message.parts.first?.text), ["Hel"])
        guard case .complete(let code, let error, _)? = results.last else {
            return XCTFail("Expected the stream to end")
        }
        XCTAssertEqual(KagentError(streamCode: code, error: error), .unavailable)
    }

    func test_streamTurn_signedOut_endsTheStreamAsSignedOutWithoutSending() async throws {
        // Given
        let http = MockKagentStreamHTTPClient()
        let repository = try makeRepository(http: http, tokenProvider: MockKagentTokenProvider())

        // When
        let turn = try await repository.streamTurn(sessionID: "s-1", agentID: "kagent/coder", text: "Hello")
        var results: [StreamResult<Lf_A2a_V1_StreamResponse>] = []
        for await result in turn.responses {
            results.append(result)
        }

        // Then
        XCTAssertTrue(http.recordedRequests.isEmpty)
        guard case .complete(let code, let error, _)? = results.last else {
            return XCTFail("Expected the stream to end")
        }
        XCTAssertEqual(KagentError(streamCode: code, error: error), .invalidConfiguration(.signedOut))
    }

    // MARK: - Private

    private func makeRepository(
        http: any HTTPClientInterface,
        tokenProvider: (any KagentAccessTokenProvider)? = nil
    ) throws -> ConnectKagentRepository {
        ConnectKagentRepository(apiClient: KagentAPIClient(
            baseURL: KagentAuthTestFixture.url(KagentTransportFixtures.serverURL),
            client: ProtocolClient(
                httpClient: KagentWholeBodyHTTPClient(underlying: http),
                config: ProtocolClientConfig(
                    host: "https://kagent.test/api",
                    networkProtocol: .grpcWeb,
                    codec: ProtoCodec(),
                    interceptors: [KagentAuthInterceptor.factory(tokenProvider: tokenProvider ?? provider)]
                )
            )
        ))
    }

    nonisolated private static func streamUpdate(text: String) -> Lf_A2a_V1_StreamResponse {
        var response = Lf_A2a_V1_StreamResponse()
        var message = Lf_A2a_V1_Message()
        message.messageID = "update"
        message.role = .agent
        var part = Lf_A2a_V1_Part()
        part.text = text
        message.parts = [part]
        response.payload = .message(message)
        return response
    }
}

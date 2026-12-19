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

    func test_streamTurn_sendsAUserMessageForTheSession_andYieldsMappedEvents() async throws {
        // Given
        let http = MockKagentStreamHTTPClient(responses: [
            Self.agentMessage(id: "m-1", text: "Hel"), Self.agentMessage(id: "m-2", text: "lo")
        ])
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.streamTurn(
            sessionID: "s-1", agentID: "kagent/coder", text: "Hello", messageID: "m-1"
        )
        var events: [KagentTurnEvent] = []
        for await event in turn.events {
            events.append(event)
        }

        // Then
        XCTAssertEqual(events, [
            .textReplaced(id: "m-1", text: "Hel"),
            .textReplaced(id: "m-2", text: "lo"),
            .finished(.completed)
        ])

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
        // The message carries the id the chat chose for it, which is what it is found again by.
        XCTAssertEqual(sent.message.messageID, "m-1")
    }

    func test_streamTurn_cancel_closesTheClientStream() async throws {
        // Given
        let http = MockKagentStreamHTTPClient()
        let repository = try makeRepository(http: http)
        let turn = try await repository.streamTurn(
            sessionID: "s-1", agentID: "kagent/coder", text: "Hello", messageID: "m-1"
        )
        for await _ in turn.events {}

        // When
        turn.cancel()

        // Then
        XCTAssertEqual(http.recordedCancelCount, 1)
    }

    func test_streamTurn_streamIsCutMidMessage_keepsTheEarlierTextAndEndsUnavailable() async throws {
        // Given
        let http = MockKagentStreamHTTPClient(
            frames: [
                MockKagentStreamHTTPClient.frame(for: Self.agentMessage(id: "m-1", text: "Hel")),
                MockKagentStreamHTTPClient.truncatedFrame(for: Self.agentMessage(id: "m-2", text: "lo"))
            ],
            closeCode: .unavailable
        )
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.streamTurn(
            sessionID: "s-1", agentID: "kagent/coder", text: "Hello", messageID: "m-1"
        )
        var events: [KagentTurnEvent] = []
        for await event in turn.events {
            events.append(event)
        }

        // Then
        XCTAssertEqual(events, [.textReplaced(id: "m-1", text: "Hel"), .failed(.unavailable)])
    }

    func test_streamTurn_signedOut_endsTheStreamAsSignedOutWithoutSending() async throws {
        // Given
        let http = MockKagentStreamHTTPClient()
        let repository = try makeRepository(http: http, tokenProvider: MockKagentTokenProvider())

        // When
        let turn = try await repository.streamTurn(
            sessionID: "s-1", agentID: "kagent/coder", text: "Hello", messageID: "m-1"
        )
        var events: [KagentTurnEvent] = []
        for await event in turn.events {
            events.append(event)
        }

        // Then
        XCTAssertTrue(http.recordedRequests.isEmpty)
        XCTAssertEqual(events, [.failed(.invalidConfiguration(.signedOut))])
    }

    func test_streamTurn_busyRefusal_endsAsSendNotAcceptedWithTheAskedPause() async throws {
        // Given: kagent refuses the send while the session settles, naming a pause in its details.
        let http = MockKagentStreamHTTPClient(
            frames: [],
            closeCode: .failedPrecondition,
            closeError: KagentTransportFixtures.sendRefusalConnectError(retryAfter: 0.1)
        )
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.streamTurn(
            sessionID: "s-1", agentID: "kagent/coder", text: "Hello", messageID: "m-1"
        )
        var events: [KagentTurnEvent] = []
        for await event in turn.events {
            events.append(event)
        }

        // Then
        XCTAssertEqual(events, [.failed(.sendNotAccepted(retryAfter: 0.1))])
    }

    func test_streamTurn_lifecycleRefusal_endsAsSendNotAcceptedWithoutAPause() async throws {
        // Given: the session is held by a lifecycle operation, and the refusal names no pause.
        let http = MockKagentStreamHTTPClient(
            frames: [],
            closeCode: .failedPrecondition,
            closeError: KagentTransportFixtures.sendRefusalConnectError(retryAfter: nil)
        )
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.streamTurn(
            sessionID: "s-1", agentID: "kagent/coder", text: "Hello", messageID: "m-1"
        )
        var events: [KagentTurnEvent] = []
        for await event in turn.events {
            events.append(event)
        }

        // Then
        XCTAssertEqual(events, [.failed(.sendNotAccepted(retryAfter: nil))])
    }

    // MARK: - Private

    /// Builds the client the way the app does, so the stream carries the factory's own settings.
    private func makeRepository(
        http: any HTTPClientInterface,
        tokenProvider: (any KagentAccessTokenProvider)? = nil
    ) throws -> ConnectKagentRepository {
        ConnectKagentRepository(apiClient: try KagentAPIClient(
            serverURL: KagentTransportFixtures.serverURL,
            tokenProvider: tokenProvider ?? provider,
            httpClient: http
        ))
    }

    nonisolated private static func agentMessage(id: String, text: String) -> Lf_A2a_V1_StreamResponse {
        var response = Lf_A2a_V1_StreamResponse()
        var message = Lf_A2a_V1_Message()
        message.messageID = id
        message.role = .agent
        var part = Lf_A2a_V1_Part()
        part.text = text
        message.parts = [part]
        response.payload = .message(message)
        return response
    }
}

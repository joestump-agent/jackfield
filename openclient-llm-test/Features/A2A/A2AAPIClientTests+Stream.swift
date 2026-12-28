//
//  A2AAPIClientTests+Stream.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// `A2AAPIClient` over the mock server: what goes on the wire for each operation, and what comes
/// back as an error.
/// The streaming operations of `A2AAPIClient` over the mock transport.
@MainActor
/// Safety: `transport` and `client` are written by `setUp` on the main actor before any test runs,
/// and only read afterwards on the main actor. The unchecked conformance lets the test's own
/// helper take an `async` argument.
final class A2AAPIClientStreamTests: XCTestCase, @unchecked Sendable {
    private var transport: MockA2ATransport!
    private var client = A2AAPIClient(endpoint: A2AFixtures.endpoint)

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://a2a-stream.test")!)
        client = A2AAPIClient(
            endpoint: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: A2AFixtures.tenant,
            transport: transport
        )
    }
    // MARK: - Tests — Streams

    func test_sendStreamingMessage_sendsStreamHeadersAndAnswersEveryEvent() async throws {
        // Given
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .stream(events: frames))

        // When
        let stream = try await client.sendStreamingMessage(Self.parameters)
        let items = await A2AAPIClientTests.collect(stream)

        // Then
        let request = try XCTUnwrap(transport.requests(for: "SendStreamingMessage").first)
        assertBindingHeaders(request, accept: "text/event-stream")
        XCTAssertEqual(request.envelope?.parameter("tenant")?.string, A2AFixtures.tenant)
        XCTAssertEqual(items.count, frames.count)
        for item in items {
            if case .failure(let error) = item { XCTFail("Unexpected failure \(error)") }
        }
        XCTAssertEqual(A2AAPIClientTests.texts(in: items), ["# Climate Change Report\n\n", "The planet is warming."])
        XCTAssertEqual(A2AAPIClientTests.states(in: items), ["TASK_STATE_WORKING", "TASK_STATE_COMPLETED"])
    }

    func test_sendStreamingMessage_crlfLineEndings_readTheSame() async throws {
        // Given
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .stream(events: frames, lineEnding: "\r\n"))

        // When
        let stream = try await client.sendStreamingMessage(Self.parameters)
        let items = await A2AAPIClientTests.collect(stream)

        // Then
        XCTAssertEqual(items.count, frames.count)
        XCTAssertEqual(A2AAPIClientTests.states(in: items), ["TASK_STATE_WORKING", "TASK_STATE_COMPLETED"])
    }

    func test_subscribeToTask_sendsIDAndTenantWithStreamHeaders() async throws {
        // Given
        transport.respond(
            to: "SubscribeToTask",
            with: .stream(events: [A2AFixtures.result(#"{"task": \#(A2AFixtures.taskResult("working"))}"#)])
        )

        // When
        let stream = try await client.subscribeToTask(id: A2AFixtures.taskID)
        _ = await A2AAPIClientTests.collect(stream)

        // Then
        let request = try XCTUnwrap(transport.requests(for: "SubscribeToTask").first)
        assertBindingHeaders(request, accept: "text/event-stream")
        XCTAssertEqual(
            request.envelope?.params,
            .object(["tenant": .string(A2AFixtures.tenant), "id": .string(A2AFixtures.taskID)])
        )
    }

    func test_stream_errorEvent_endsTheStreamWithTheMappedError() async throws {
        // Given
        let first = A2AFixtures.result(#"{"task": \#(A2AFixtures.taskResult("working"))}"#)
        transport.respond(
            to: "SendStreamingMessage",
            with: .stream(events: [first, A2AFixtures.failure(code: -32603), first])
        )

        // When
        let stream = try await client.sendStreamingMessage(Self.parameters)
        let items = await A2AAPIClientTests.collect(stream)

        // Then
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(A2AAPIClientTests.states(in: items), ["TASK_STATE_WORKING"])
        XCTAssertEqual(items.last, .failure(.serverError))
    }

    func test_stream_eventThatCannotBeRead_failsTheStream() async throws {
        // Given
        let someoneElses = A2AFixtures.result(A2AFixtures.taskResult("working"))
            .replacingOccurrences(of: A2AFixtures.idPlaceholder, with: "another-id")
        let events = [#"{"task": {}}"#, "not an envelope", someoneElses]
        for event in events {
            transport.respond(to: "SendStreamingMessage", with: .stream(events: [event]))

            // When
            let stream = try await client.sendStreamingMessage(Self.parameters)
            let items = await A2AAPIClientTests.collect(stream)

            // Then
            XCTAssertEqual(items, [.failure(.invalidResponse)], event)
        }
    }

    func test_stream_refusedWithFailureStatusAndJSONRPCError_throwsTheCode() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .json(status: 400, body: A2AFixtures.failure(code: -32004)))

        // When / Then
        await assertThrowsEqual(try await client.sendStreamingMessage(Self.parameters), .unsupportedOperation)
    }

    func test_stream_refusedAsNotAccepted_throwsTheRefusalWithItsPause() async throws {
        // Given: the three ways a refusal reaches the client, and both shapes of its detail.
        let bodies: [(body: String, error: A2AError)] = [
            (A2AFixtures.sendNotAccepted(retryAfterMs: "100"), .sendNotAccepted(retryAfter: 0.1)),
            (
                A2AFixtures.sendNotAccepted(retryAfterMs: "2500", isDetailInArray: false),
                .sendNotAccepted(retryAfter: 2.5)
            ),
            (A2AFixtures.sendNotAccepted(retryAfterMs: "soon"), .sendNotAccepted(retryAfter: nil)),
            (A2AFixtures.sendNotAccepted(retryAfterMs: "0"), .sendNotAccepted(retryAfter: nil))
        ]
        for entry in bodies {
            for status in [200, 400] {
                transport.respond(to: "SendStreamingMessage", with: .json(status: status, body: entry.body))

                // When / Then
                await assertThrowsEqual(try await client.sendStreamingMessage(Self.parameters), entry.error)
            }
        }
    }

    func test_stream_eventRefusedAsNotAccepted_endsWithTheRefusal() async throws {
        // Given
        transport.respond(
            to: "SendStreamingMessage",
            with: .stream(events: [A2AFixtures.sendNotAccepted(retryAfterMs: "100")])
        )

        // When
        let items = await A2AAPIClientTests.collect(try await client.sendStreamingMessage(Self.parameters))

        // Then
        XCTAssertEqual(items, [.failure(.sendNotAccepted(retryAfter: 0.1))])
    }

    func test_stream_refusedWithSuccessStatusAndJSONRPCError_throwsTheCode() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .json(body: A2AFixtures.failure(code: -32001)))

        // When / Then
        await assertThrowsEqual(try await client.sendStreamingMessage(Self.parameters), .taskNotFound)
    }

    func test_stream_answerThatIsNotAnEventStream_isInvalidResponse() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .json(body: "{}"))

        // When / Then
        await assertThrowsEqual(try await client.sendStreamingMessage(Self.parameters), .invalidResponse)
    }

    func test_stream_answerWithFailureStatusAndNoJSONRPC_mapsTheStatus() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .json(status: 404, body: "<html>Not here</html>"))

        // When / Then
        await assertThrowsEqual(try await client.sendStreamingMessage(Self.parameters), .httpStatus(code: 404))
    }

    func test_stream_connectionFailsBeforeAnAnswer_isTransportFailure() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .failure(URLError(.networkConnectionLost)))

        // When / Then
        await assertThrowsEqual(try await client.sendStreamingMessage(Self.parameters), .transportFailure)
    }

    func test_stream_cancelled_closesTheRequestAndEndsSilently() async throws {
        // Given
        let first = A2AFixtures.result(#"{"task": \#(A2AFixtures.taskResult("working"))}"#)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: [first]))
        let delivery = transport.expectationForDelivery(to: "SendStreamingMessage")
        let stream = try await client.sendStreamingMessage(Self.parameters)
        let firstItem = expectation(description: "The first frame arrives")
        let collected = Task {
            var items: [A2AWireStreamItem] = []
            for await item in stream.events {
                items.append(item)
                if items.count == 1 { firstItem.fulfill() }
            }
            return items
        }

        // When: the first frame has arrived, then the stream is cancelled.
        await fulfillment(of: [delivery, firstItem], timeout: 5)
        stream.cancel()

        // Then
        let items = await collected.value
        XCTAssertEqual(A2AAPIClientTests.states(in: items), ["TASK_STATE_WORKING"])
        XCTAssertGreaterThanOrEqual(transport.cancelledStreamCount, 1)
        XCTAssertFalse(items.contains { if case .failure = $0 { true } else { false } })
    }

    // MARK: - Private

    private static var parameters: A2AWire.SendParameters {
        A2AWire.SendParameters(
            tenant: nil,
            message: A2AWire.Message(A2AMessage(messageID: "m1", contextID: "c1", taskID: "t1", text: "Hello")),
            configuration: nil,
            metadata: nil
        )
    }

    private func assertBindingHeaders(
        _ request: MockA2ATransport.Request, accept: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(request.header("Content-Type"), "application/json", file: file, line: line)
        XCTAssertEqual(request.header("Accept"), accept, file: file, line: line)
        XCTAssertEqual(request.header("A2A-Version"), "1.0", file: file, line: line)
    }

    private func assertThrowsEqual<T: Sendable>(
        _ expression: @autoclosure @Sendable () async throws -> T,
        _ expected: A2AError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await expression()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? A2AError, expected, file: file, line: line)
        }
    }
}

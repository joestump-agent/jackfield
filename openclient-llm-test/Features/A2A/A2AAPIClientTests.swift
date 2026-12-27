//
//  A2AAPIClientTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// `A2AAPIClient` over the mock server: what goes on the wire for each operation, and what comes
/// back as an error.
@MainActor
/// Safety: `transport` and `client` are written by `setUp` on the main actor before any test runs,
/// and only read afterwards on the main actor. The unchecked conformance lets the test's own
/// helper take an `async` argument.
final class A2AAPIClientTests: XCTestCase, @unchecked Sendable {
    private var transport: MockA2ATransport!
    private var client = A2AAPIClient(endpoint: A2AFixtures.endpoint)

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://a2a-client.test")!)
        client = makeClient(tenant: A2AFixtures.tenant)
    }

    // MARK: - Tests — Agent card

    func test_agentCard_serverAddress_getsTheWellKnownCardWithTheVersionHeader() async throws {
        // Given
        let cardURL = try A2AServerAddress.cardURL(from: transport.baseURL.absoluteString)
        transport.respond(to: "GET", with: .json(body: A2AFixtures.specificationCard))

        // When
        let card = try await client.agentCard(at: cardURL)

        // Then
        XCTAssertEqual(card.name, "GeoSpatial Route Planner Agent")
        let request = try XCTUnwrap(transport.requests(forPath: "/.well-known/agent-card.json").first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.header("A2A-Version"), "1.0")
        XCTAssertEqual(request.header("Accept"), "application/json")
        XCTAssertNil(request.header("Authorization"))
    }

    func test_agentCard_notThere_throwsAgentCardNotFound() async throws {
        // Given
        let cardURL = try A2AServerAddress.cardURL(from: transport.baseURL.absoluteString)

        // When / Then
        await assertThrowsEqual(try await client.agentCard(at: cardURL), .agentCardNotFound)
    }

    func test_agentCard_refusedOrUnreadable_throwsWhatItMeans() async throws {
        // Given
        let cardURL = try A2AServerAddress.cardURL(from: transport.baseURL.absoluteString)

        // When / Then
        transport.respond(to: "GET", with: .json(status: 401, body: ""))
        await assertThrowsEqual(try await client.agentCard(at: cardURL), .authenticationRequired)
        transport.respond(to: "GET", with: .json(body: "<html>A portal</html>"))
        await assertThrowsEqual(try await client.agentCard(at: cardURL), .invalidResponse)
        transport.respond(to: "GET", with: .failure(URLError(.cannotConnectToHost)))
        await assertThrowsEqual(try await client.agentCard(at: cardURL), .transportFailure)
    }

    // MARK: - Tests — Unary requests

    func test_sendMessage_sendsTheBindingHeadersTheTenantAndTheMessage() async throws {
        // Given
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(A2AFixtures.messageResult)))

        // When
        _ = try await client.sendMessage(Self.parameters)

        // Then
        let request = try XCTUnwrap(transport.requests(for: "SendMessage").first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url, transport.baseURL.appendingPathComponent("a2a/v1"))
        assertBindingHeaders(request, accept: "application/json")
        let envelope = try XCTUnwrap(request.envelope)
        XCTAssertEqual(envelope.jsonrpc, "2.0")
        XCTAssertEqual(envelope.parameter("tenant")?.string, A2AFixtures.tenant)
        XCTAssertEqual(envelope.parameter("message"), .object([
            "messageId": .string("m1"),
            "contextId": .string("c1"),
            "taskId": .string("t1"),
            "role": .string("ROLE_USER"),
            "parts": .array([.object(["text": .string("Hello"), "mediaType": .string("text/plain")])])
        ]))
    }

    func test_sendMessage_answerWithTaskOrMessage_decodesIt() async throws {
        // Given
        transport.respond(
            to: "SendMessage",
            with: .json(body: A2AFixtures.result(#"{"task": \#(A2AFixtures.taskResult("working"))}"#))
        )

        // When
        let asTask = try await client.sendMessage(Self.parameters)

        // Then
        XCTAssertEqual(asTask.task?.id, A2AFixtures.taskID)
        XCTAssertEqual(asTask.task?.status.state, "TASK_STATE_WORKING")

        // Given
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(A2AFixtures.messageResult)))

        // When
        let asMessage = try await client.sendMessage(Self.parameters)

        // Then
        XCTAssertEqual(asMessage.message?.messageId, "msg-uuid")
        XCTAssertNil(asMessage.task)
    }

    func test_getTask_sendsIDHistoryLengthAndTenant() async throws {
        // Given
        let base = A2AFixtures.taskResult().dropFirst().dropLast()
        let result = "{\(base), \"history\": [\(A2AFixtures.history)]}"
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(result)))

        // When
        let task = try await client.getTask(id: A2AFixtures.taskID, historyLength: 10)

        // Then
        XCTAssertEqual(task.history?.count, 2)
        let envelope = try XCTUnwrap(transport.requests(for: "GetTask").first?.envelope)
        XCTAssertEqual(envelope.parameter("tenant")?.string, A2AFixtures.tenant)
        XCTAssertEqual(envelope.stringParameter("id"), A2AFixtures.taskID)
        XCTAssertEqual(envelope.parameter("historyLength")?.integer, 10)
    }

    func test_getTask_withoutHistoryLength_leavesTheFieldOut() async throws {
        // Given
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed"))))

        // When
        _ = try await client.getTask(id: A2AFixtures.taskID)

        // Then
        let envelope = try XCTUnwrap(transport.requests(for: "GetTask").first?.envelope)
        XCTAssertNil(envelope.parameter("historyLength"))
    }

    func test_cancelTask_sendsIDAndTenantAndAnswersTheTask() async throws {
        // Given
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("canceled"))))

        // When
        let task = try await client.cancelTask(id: A2AFixtures.taskID)

        // Then
        XCTAssertEqual(task.status.state, "TASK_STATE_CANCELED")
        let envelope = try XCTUnwrap(transport.requests(for: "CancelTask").first?.envelope)
        XCTAssertEqual(envelope.stringParameter("id"), A2AFixtures.taskID)
        XCTAssertEqual(envelope.parameter("tenant")?.string, A2AFixtures.tenant)
        XCTAssertNil(envelope.parameter("historyLength"))
    }

    func test_listTasks_sendsEveryNarrowingField() async throws {
        // Given
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(#"{"tasks":[],"nextPageToken":""}"#)))

        // When
        _ = try await client.listTasks(Self.listParameters)

        // Then
        let envelope = try XCTUnwrap(transport.requests(for: "ListTasks").first?.envelope)
        XCTAssertEqual(envelope.params, .object([
            "tenant": .string(A2AFixtures.tenant),
            "contextId": .string("c1"),
            "status": .string("TASK_STATE_WORKING"),
            "pageSize": .number(50),
            "pageToken": .string("cursor"),
            "historyLength": .number(0),
            "statusTimestampAfter": .string("2025-10-28T10:30:00Z"),
            "includeArtifacts": .bool(false)
        ]))
    }

    func test_unaryRequest_interfaceWithoutTenant_sendsNoTenantField() async throws {
        // Given
        client = makeClient(tenant: "")
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed"))))

        // When
        _ = try await client.getTask(id: A2AFixtures.taskID)

        // Then
        let envelope = try XCTUnwrap(transport.requests(for: "GetTask").first?.envelope)
        XCTAssertNil(envelope.parameter("tenant"))
        XCTAssertEqual(envelope.params, .object(["id": .string(A2AFixtures.taskID)]))
    }

    // MARK: - Tests — Unary answers

    func test_unaryRequest_errorEnvelope_mapsTheCode() async throws {
        // Given
        let codes: [(code: Int, error: A2AError)] = [
            (-32001, .taskNotFound), (-32002, .taskNotCancelable), (-32005, .contentTypeNotSupported),
            (-32602, .invalidParameters), (-32603, .serverError), (-32004, .unsupportedOperation),
            (-32009, .protocolVersionNotSupported), (-32042, .unrecognisedError(code: -32042))
        ]
        for entry in codes {
            transport.respond(to: "GetTask", with: .json(body: A2AFixtures.failure(code: entry.code)))

            // When / Then
            await assertThrowsEqual(try await client.getTask(id: A2AFixtures.taskID), entry.error)
        }
    }

    func test_unaryRequest_answerToAnotherRequest_isInvalidResponse() async throws {
        // Given
        let body = A2AFixtures.result(A2AFixtures.taskResult("completed"))
            .replacingOccurrences(of: A2AFixtures.idPlaceholder, with: "another-id")
        transport.respond(to: "GetTask", with: .json(body: body))

        // When / Then
        await assertThrowsEqual(try await client.getTask(id: A2AFixtures.taskID), .invalidResponse)
    }

    func test_unaryRequest_answerThatCannotBeRead_isInvalidResponse() async throws {
        // Given
        let bodies = [
            #"{"jsonrpc": "2.0", "id": "@@ID@@"}"#,
            #"{"jsonrpc": "1.0", "id": "@@ID@@", "result": {}}"#,
            "not json",
            A2AFixtures.result(A2AFixtures.messageResult)
        ]
        for body in bodies {
            transport.respond(to: "GetTask", with: .json(body: body))

            // When / Then
            await assertThrowsEqual(try await client.getTask(id: A2AFixtures.taskID), .invalidResponse)
        }
    }

    func test_unaryRequest_failureStatusWithoutJSONRPCBody_mapsTheStatus() async throws {
        // Given
        let statuses: [(status: Int, error: A2AError)] = [
            (401, .authenticationRequired), (403, .permissionDenied), (503, .transportFailure),
            (400, .httpStatus(code: 400)), (404, .httpStatus(code: 404))
        ]
        for entry in statuses {
            transport.respond(to: "GetTask", with: .json(status: entry.status, body: "<html>Bad gateway</html>"))

            // When / Then
            await assertThrowsEqual(try await client.getTask(id: A2AFixtures.taskID), entry.error)
        }
    }

    func test_unaryRequest_failureStatusWithJSONRPCErrorInItsBody_mapsTheCode() async throws {
        // Given
        transport.respond(to: "GetTask", with: .json(status: 400, body: A2AFixtures.failure(code: -32002)))

        // When / Then
        await assertThrowsEqual(try await client.getTask(id: A2AFixtures.taskID), .taskNotCancelable)
    }

    func test_unaryRequest_connectionFailure_isRetryableTransportFailure() async throws {
        // Given
        transport.respond(to: "GetTask", with: .failure(URLError(.networkConnectionLost)))

        // When / Then
        await assertThrowsEqual(try await client.getTask(id: A2AFixtures.taskID), .transportFailure)
    }

    func test_unaryRequest_cancelledWhileWaiting_endsAsCancellation() async throws {
        // Given
        transport.respond(to: "GetTask", with: .stall)
        let client = self.client
        let request = Task { try await client.getTask(id: A2AFixtures.taskID) }
        let delivery = transport.expectationForDelivery(to: "GetTask")

        // When
        await fulfillment(of: [delivery], timeout: 5)
        request.cancel()

        // Then
        do {
            _ = try await request.value
            XCTFail("A cancelled request must not answer")
        } catch {
            let isCancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            XCTAssertTrue(isCancelled, "\(error)")
            XCTAssertFalse(error is A2AError, "Cancellation is control flow, not a failure")
        }
    }

    // MARK: - Private

    func makeClient(tenant: String) -> A2AAPIClient {
        // The interface URL is under the mock server's own host, which is how requests reach it.
        A2AAPIClient(
            endpoint: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: tenant, transport: transport
        )
    }

    private static var parameters: A2AWire.SendParameters {
        A2AWire.SendParameters(
            tenant: nil,
            message: A2AWire.Message(A2AMessage(messageID: "m1", contextID: "c1", taskID: "t1", text: "Hello")),
            configuration: nil,
            metadata: nil
        )
    }

    private static var listParameters: A2AWire.ListTasksParameters {
        A2AWire.ListTasksParameters(
            tenant: nil,
            contextId: "c1",
            status: "TASK_STATE_WORKING",
            pageSize: 50,
            pageToken: "cursor",
            historyLength: 0,
            statusTimestampAfter: "2025-10-28T10:30:00Z",
            includeArtifacts: false
        )
    }

    private func assertBindingHeaders(
        _ request: MockA2ATransport.Request, accept: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(request.header("Content-Type"), "application/json", file: file, line: line)
        XCTAssertEqual(request.header("Accept"), accept, file: file, line: line)
        XCTAssertEqual(request.header("A2A-Version"), "1.0", file: file, line: line)
    }

    func assertThrowsEqual<T: Sendable>(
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

    /// Reads a stream to its end and answers every item it gave.
    static func collect(_ stream: A2AWireStream) async -> [A2AWireStreamItem] {
        var items: [A2AWireStreamItem] = []
        for await item in stream.events { items.append(item) }
        return items
    }

    /// The states the stream's results named, in order.
    static func states(in items: [A2AWireStreamItem]) -> [String] {
        var states: [String] = []
        for item in items {
            guard case .result(let result) = item else { continue }
            if let state = result.task?.status.state { states.append(state) }
            if let state = result.statusUpdate?.status.state { states.append(state) }
        }
        return states
    }

    /// The text the stream's artifact updates carried, in order.
    static func texts(in items: [A2AWireStreamItem]) -> [String] {
        var texts: [String] = []
        for item in items {
            guard case .result(let result) = item, let update = result.artifactUpdate else { continue }
            texts += update.artifact.parts.compactMap(\.text)
        }
        return texts
    }
}

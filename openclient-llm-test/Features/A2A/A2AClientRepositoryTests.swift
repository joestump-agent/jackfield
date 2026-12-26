//
//  A2AClientRepositoryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// `A2AClientRepository` over the mock server: every operation as the repository answers it in
/// feature models, with the turn's events in one shape.
@MainActor
/// Safety: `server` and `client` are written by `setUp` on the main actor before any test runs,
/// and only read afterwards on the main actor. The unchecked conformance lets the test's own
/// helper take an `async` argument.
final class A2AClientRepositoryTests: XCTestCase, @unchecked Sendable {
    var transport: MockA2ATransport!

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://a2a-repo.test")!)
    }

    // MARK: - Tests — Unary operations

    func test_sendMessage_taskAnswer_answersTheFeatureModel() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(
            #"{"task": \#(A2AFixtures.taskResult("working"))}"#
        )))

        // When
        let result = try await repository.sendMessage(Self.request)

        // Then
        guard case .task(let task) = result else { return XCTFail("Expected a task, got \(result)") }
        XCTAssertEqual(task.id, A2AFixtures.taskID)
        XCTAssertEqual(task.contextID, A2AFixtures.contextID)
        XCTAssertEqual(task.status.state, .working)
        XCTAssertEqual(task.status.timestamp, Self.timestamp)
        XCTAssertEqual(task.metadata["team"], .string("routing"))
        let envelope = try XCTUnwrap(transport.requests(for: "SendMessage").first?.envelope)
        XCTAssertEqual(envelope.parameter("tenant")?.string, A2AFixtures.tenant)
        XCTAssertEqual(envelope.parameter("message")?.string, nil)
        let message = try XCTUnwrap(envelope.parameter("message"))
        XCTAssertEqual(message, .object([
            "messageId": .string("m1"), "contextId": .string("c1"), "role": .string("ROLE_USER"),
            "parts": .array([.object(["text": .string("Hello"), "mediaType": .string("text/plain")])])
        ]))
        XCTAssertEqual(envelope.parameter("configuration"), .object([:]))
    }

    func test_sendMessage_directReply_answersTheMessage() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(A2AFixtures.messageResult)))

        // When
        let result = try await repository.sendMessage(Self.request)

        // Then
        XCTAssertEqual(result, .message(Self.directReply))
    }

    func test_sendMessage_answerWithNeitherTaskNorMessage_isInvalidResponse() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result("{}")))

        // When / Then
        await assertThrowsEqual(try await repository.sendMessage(Self.request), .invalidResponse)
    }

    func test_sendMessage_refused_mapsTheErrorAndSendsNoSecondRequest() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.failure(code: -32005)))

        // When / Then
        await assertThrowsEqual(try await repository.sendMessage(Self.request), .contentTypeNotSupported)
        XCTAssertEqual(transport.requests(for: "SendMessage").count, 1)
    }

    func test_getTask_mapsEveryPartKindHistoryAndTime() async throws {
        // Given
        let repository = makeRepository()
        let task = A2AFixtures.taskResult("completed", artifactParts: A2AFixtures.everyPartJSON)
        let withHistory = String(task.dropLast()) + ", \"history\": [\(A2AFixtures.history)]}"
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(withHistory)))

        // When
        let answer = try await repository.getTask(id: A2AFixtures.taskID, historyLength: 4)

        // Then
        XCTAssertEqual(answer.status.state, .completed)
        XCTAssertEqual(answer.history.map(\.messageID), ["msg-1", "msg-2"])
        XCTAssertEqual(answer.history.last?.role, .agent)
        XCTAssertEqual(answer.history.last?.metadata["note"], .bool(true))
        let artifact = try XCTUnwrap(answer.artifacts.first)
        XCTAssertEqual(artifact.artifactID, "artifact-uuid")
        XCTAssertEqual(artifact.name, "Report")
        XCTAssertTrue(artifact.metadata.isEmpty)
        XCTAssertEqual(artifact.extensions, [])
        // One text, one file by URL, one file by bytes, and one data part: the two that cannot
        // be read are not there.
        XCTAssertEqual(artifact.parts.count, 4)
        XCTAssertEqual(artifact.parts.first?.text, "Hello")
        XCTAssertEqual(artifact.parts.last, .data(A2ADataPart(
            data: .object(["origin": .object(["lat": .number(37.422)])]),
            mediaType: "application/geo+json",
            metadata: [:]
        )))
        let envelope = try XCTUnwrap(transport.requests(for: "GetTask").first?.envelope)
        XCTAssertEqual(envelope.parameter("historyLength")?.integer, 4)
    }

    func test_listTasks_followsEveryPageAndMergesTheTasks() async throws {
        // Given
        let repository = makeRepository()
        let first = #"{"tasks": [\#(A2AFixtures.taskResult("completed"))], "nextPageToken": "page-2"}"#
        let second = #"{"tasks": [\#(A2AFixtures.taskResult("working", artifactText: "So far"))], "nextPageToken": ""}"#
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(first)))
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(second)))

        // When
        let tasks = try await repository.listTasks(Self.query)

        // Then
        XCTAssertEqual(tasks.map(\.status.state), [.completed, .working])
        let requests = transport.requests(for: "ListTasks")
        XCTAssertEqual(requests.count, 2)
        XCTAssertNil(requests[0].envelope?.parameter("pageToken"))
        XCTAssertEqual(requests[1].envelope?.stringParameter("pageToken"), "page-2")
        XCTAssertEqual(requests[0].envelope?.parameter("contextId")?.string, "c1")
        // A query that wants artifacts sends the flag as true, never omits it: the server reads a
        // missing field as false and would strip the artifacts that carry the agent's reply.
        XCTAssertEqual(requests[0].envelope?.parameter("includeArtifacts")?.bool, true)
    }

    func test_listTasks_singlePageWithEmptyToken_askOnce() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(
            to: "ListTasks", with: .json(body: A2AFixtures.result(#"{"tasks": [], "nextPageToken": ""}"#))
        )

        // When
        let tasks = try await repository.listTasks(Self.query)

        // Then
        XCTAssertEqual(tasks, [])
        XCTAssertEqual(transport.requests(for: "ListTasks").count, 1)
    }

    func test_listTasks_queryWithoutArtifacts_asksForNoneAndOmitsStatus() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(
            to: "ListTasks", with: .json(body: A2AFixtures.result(#"{"tasks": [], "nextPageToken": ""}"#))
        )
        var query = Self.query
        query.includeArtifacts = false
        query.status = nil

        // When
        _ = try await repository.listTasks(query)

        // Then
        let envelope = try XCTUnwrap(transport.requests(for: "ListTasks").first?.envelope)
        XCTAssertEqual(envelope.parameter("includeArtifacts")?.bool, false)
        XCTAssertNil(envelope.parameter("status"))
    }

    func test_listTasks_pageThatRepeatsItsToken_isInvalidResponse() async throws {
        // Given
        let repository = makeRepository()
        let page = #"{"tasks": [], "nextPageToken": "again"}"#
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(page)))
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(page)))

        // When / Then
        await assertThrowsEqual(try await repository.listTasks(Self.query), .invalidResponse)
        XCTAssertEqual(transport.requests(for: "ListTasks").count, 2)
    }

    func test_cancelTask_answersTheTaskInTheStateTheServerLeftIt() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("canceled"))))

        // When
        let task = try await repository.cancelTask(id: A2AFixtures.taskID)

        // Then
        XCTAssertEqual(task.id, A2AFixtures.taskID)
        XCTAssertEqual(task.status.state, .canceled)
        XCTAssertEqual(transport.requests(for: "CancelTask").first?.envelope?.stringParameter("id"), A2AFixtures.taskID)
    }

    func test_cancelTask_taskThatAlreadyFinished_mapsTheRefusal() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.failure(code: -32002)))

        // When / Then
        await assertThrowsEqual(try await repository.cancelTask(id: A2AFixtures.taskID), .taskNotCancelable)
    }

    func test_getTask_unknownTask_mapsTheRefusal() async throws {
        // Given
        let repository = makeRepository()
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.failure(code: -32001)))

        // When / Then
        await assertThrowsEqual(try await repository.getTask(id: "nope", historyLength: nil), .taskNotFound)
    }

    // MARK: - Private

    static let timestamp = Date(timeIntervalSince1970: 1_761_643_800)

    /// The direct reply of `A2AFixtures.messageResult`, as the repository maps it.
    static let directReply = A2AMessage(
        messageID: "msg-uuid", contextID: "context-uuid", taskID: "", role: .agent,
        parts: [.text(A2ATextPart(text: "Hi.", mediaType: "", metadata: [:]))],
        metadata: [:], extensions: [], referenceTaskIDs: []
    )

    /// A stream result that wraps a task in the state named by its short name.
    static func taskResult(_ state: String) -> String {
        "{\"task\": \(A2AFixtures.taskResult(state))}"
    }

    static var request: A2ASendRequest {
        A2ASendRequest(A2AMessage(messageID: "m1", contextID: "c1", text: "Hello"))
    }

    private static var query: A2ATaskQuery {
        var query = A2ATaskQuery()
        query.contextID = "c1"
        query.status = .working
        return query
    }

    func makeRepository(streaming: Bool = false, clock: A2ATestClock? = nil) -> A2AClientRepository {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: A2AFixtures.tenant,
            supportsStreaming: streaming
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = clock ?? A2ATestClock()
        return A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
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

    /// Reads a turn's events to their end and answers them.
    static func collect(_ stream: A2ATurnStream) async -> [A2ATurnEvent] {
        var events: [A2ATurnEvent] = []
        for await event in stream.events { events.append(event) }
        return events
    }
}

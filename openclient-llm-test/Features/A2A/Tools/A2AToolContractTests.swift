//
//  A2AToolContractTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The A2A tool contract over the mock transport: the tool definitions and their Codable shapes,
/// the mappings from catalog entries, tasks, and turn events into the contract's payloads, and the
/// error mapping for every failure a call can hit.
@MainActor
/// Safety: `transport` is written by `setUp` on the main actor before any test runs and only read
/// afterwards on the main actor. The unchecked conformance lets the test's own helper take an
/// `async` argument.
final class A2AToolContractTests: XCTestCase, @unchecked Sendable {
    private var transport: MockA2ATransport!

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://a2a-tools.test")!)
    }

    // MARK: - Tests — Tool definitions

    func test_definitions_theFourTools_declareTheContractNamesAndRequiredFields() throws {
        // When
        let names = A2AToolDefinitions.all.map { $0.function.name }

        // Then
        XCTAssertEqual(names, ["list_a2a_agents", "call_a2a_agent", "a2a_task_status", "a2a_cancel_task"])
        XCTAssertEqual(A2AToolName.allCases.map(\.rawValue), names)

        let call = try XCTUnwrap(A2AToolDefinitions.all.dropFirst().first)
        XCTAssertEqual(Set(call.function.parameters.properties.keys), [
            "agentId", "message", "contextId", "taskId", "wait", "timeoutSeconds"
        ])
        XCTAssertEqual(call.function.parameters.required, ["agentId", "message"])
        XCTAssertEqual(call.function.parameters.properties["wait"]?.enum, ["stream", "return"])

        let status = try XCTUnwrap(A2AToolDefinitions.all.dropFirst(2).first)
        XCTAssertEqual(status.function.parameters.required, ["taskId"])
        XCTAssertEqual(Set(status.function.parameters.properties.keys), ["taskId", "contextId"])

        let cancel = try XCTUnwrap(A2AToolDefinitions.all.last)
        XCTAssertEqual(cancel.function.parameters.required, ["taskId"])
        XCTAssertTrue(A2AToolDefinitions.listAgents.function.parameters.properties.isEmpty)
    }

    func test_definitions_encodeToTheJSONSchemaShapeTheModelReads() throws {
        // When
        let data = try JSONEncoder().encode(A2AToolDefinitions.callAgent)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        // Then
        XCTAssertEqual(object["type"] as? String, "function")
        let function = try XCTUnwrap(object["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, "call_a2a_agent")
        let parameters = try XCTUnwrap(function["parameters"] as? [String: Any])
        XCTAssertEqual(parameters["type"] as? String, "object")
        XCTAssertEqual(parameters["additionalProperties"] as? Bool, false)
        let properties = try XCTUnwrap(parameters["properties"] as? [String: Any])
        XCTAssertNotNil(properties["agentId"])
        XCTAssertNotNil(properties["timeoutSeconds"])
    }

    // MARK: - Tests — Codable shapes

    func test_callAgentInput_omittedWait_defaultsToStream() throws {
        // Given
        let json = #"{"agentId": "agent-1", "message": "Hello"}"#

        // When
        let input = try JSONDecoder().decode(A2ACallAgentInput.self, from: Data(json.utf8))

        // Then
        XCTAssertEqual(input.wait, .stream)
        XCTAssertNil(input.contextId)
        XCTAssertNil(input.taskId)
        XCTAssertNil(input.timeoutSeconds)
    }

    func test_callAgentInput_explicitWaitAndOptionals_roundTrip() throws {
        // Given
        let json = #"{"agentId": "agent-1", "message": "Hello", "contextId": "ctx-1","#
            + #""taskId": "task-1", "wait": "return", "timeoutSeconds": 30}"#

        // When
        let input = try JSONDecoder().decode(A2ACallAgentInput.self, from: Data(json.utf8))
        let data = try JSONEncoder().encode(input)
        let decoded = try JSONDecoder().decode(A2ACallAgentInput.self, from: data)

        // Then
        XCTAssertEqual(input.wait, .returnValue)
        XCTAssertEqual(input.contextId, "ctx-1")
        XCTAssertEqual(input.taskId, "task-1")
        XCTAssertEqual(input.timeoutSeconds, 30)
        XCTAssertEqual(decoded, input)
    }

    func test_taskState_everyProtocolState_mapsToTheContractStates() {
        // When / Then
        XCTAssertEqual(A2AToolTaskState(.unspecified), .working)
        XCTAssertEqual(A2AToolTaskState(.submitted), .working)
        XCTAssertEqual(A2AToolTaskState(.working), .working)
        XCTAssertEqual(A2AToolTaskState(.inputRequired), .inputRequired)
        XCTAssertEqual(A2AToolTaskState(.authRequired), .inputRequired)
        XCTAssertEqual(A2AToolTaskState(.completed), .completed)
        XCTAssertEqual(A2AToolTaskState(.failed), .failed)
        XCTAssertEqual(A2AToolTaskState(.rejected), .failed)
        XCTAssertEqual(A2AToolTaskState(.canceled), .cancelled)
        XCTAssertEqual(A2AToolTaskState.working.rawValue, "working")
        XCTAssertEqual(A2AToolTaskState.inputRequired.rawValue, "inputRequired")
        XCTAssertEqual(A2AToolTaskState.cancelled.rawValue, "cancelled")
    }

    // MARK: - Tests — Error mapping

    func test_toolError_everyA2AError_mapsToTheContractError() {
        // When / Then
        XCTAssertEqual(A2AToolError(a2a: .authenticationRequired), .notSignedIn)
        XCTAssertEqual(
            A2AToolError(a2a: .permissionDenied),
            .agentReported(
                code: "permissionDenied", message: A2AError.permissionDenied.localizedDescription
            )
        )
        XCTAssertEqual(A2AToolError(a2a: .timedOut), .timeout)
        XCTAssertEqual(A2AToolError(a2a: .transportFailure), .network)
        let taskNotFound = A2AError.taskNotFound
        XCTAssertEqual(
            A2AToolError(a2a: .taskNotFound),
            .agentReported(code: "taskNotFound", message: taskNotFound.localizedDescription)
        )
        let unrecognised = A2AError.unrecognisedError(code: -32042)
        XCTAssertEqual(
            A2AToolError(a2a: unrecognised),
            .agentReported(code: "-32042", message: unrecognised.localizedDescription)
        )
    }

    func test_toolError_cancellationAndTransportFailures_mapToCancelledAndNetwork() {
        // When / Then
        XCTAssertEqual(A2AToolError(CancellationError()), .cancelled)
        XCTAssertEqual(A2AToolError(URLError(.cancelled)), .cancelled)
        XCTAssertEqual(A2AToolError(URLError(.notConnectedToInternet)), .network)
        XCTAssertEqual(A2AToolError(NSError(domain: "test", code: 1)), .internalError)
        XCTAssertEqual(A2AToolError.timeout.code, "timeout")
        XCTAssertEqual(A2AToolError.permissionDenied.code, "permissionDenied")
    }

    // MARK: - Tests — Invocation over the transport

    func test_callAgent_streamCompletedTurn_foldsStateResponseAndArtifact() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .stream(events: frames))

        // When
        let stream = try await repository.startTurn(Self.request)
        let events = await Self.collect(stream)
        let result = A2AToolResult.fold(events)

        // Then
        XCTAssertEqual(result.taskId, A2AFixtures.taskID)
        XCTAssertEqual(result.contextId, A2AFixtures.contextID)
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.finalResponse, "# Climate Change Report\n\nThe planet is warming.")
        XCTAssertEqual(result.artifacts.count, 1)
        XCTAssertEqual(result.artifacts.first?.artifactId, "artifact-uuid")
        XCTAssertEqual(result.artifacts.first?.name, "")
        XCTAssertFalse(result.openInAgentChat)
        XCTAssertNil(result.error)
        XCTAssertNil(result.inputRequired)
    }

    func test_callAgent_inputRequiredTurn_carriesTheQuestionsAndStaysOpen() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let task = A2AFixtures.taskID
        let taskStarted = #"{"task": {"id": "\#(task)", "contextId": "ctx-1","#
            + #""status": {"state": "TASK_STATE_WORKING"}}}"#
        let inputRequired = #"{"statusUpdate": {"taskId": "\#(task)", "contextId": "ctx-1","#
            + #""status": {"state": "TASK_STATE_INPUT_REQUIRED", "timestamp": "2025-10-28T10:30:00.000Z","#
            + #""message": {"messageId": "msg-q", "contextId": "ctx-1", "taskId": "\#(task)", "role": "ROLE_AGENT","#
            + #""parts": [{"text": "Two questions", "mediaType": "text/plain"}],"#
            + #""metadata": {"https://kagent.dev/extensions/hitl/v1": {"type": "ask_user_request", "id": "req-1","#
            + #""questions": [{"question": "Which route?", "choices": ["Fast", "Scenic"], "multiple": false}]}},"#
            + #""extensions": ["https://kagent.dev/extensions/hitl/v1"]}}}}"#
        transport.respond(
            to: "SendStreamingMessage",
            with: .stream(events: [taskStarted, inputRequired].map(A2AFixtures.result))
        )

        // When
        let stream = try await repository.startTurn(Self.request)
        let events = await Self.collect(stream)
        let result = A2AToolResult.fold(events)

        // Then
        XCTAssertEqual(result.state, .inputRequired)
        XCTAssertTrue(result.openInAgentChat)
        let inputRequiredPayload = try XCTUnwrap(result.inputRequired)
        XCTAssertEqual(inputRequiredPayload.requestId, "req-1")
        XCTAssertEqual(inputRequiredPayload.questions.count, 1)
        XCTAssertEqual(inputRequiredPayload.questions.first?.prompt, "Which route?")
        XCTAssertEqual(inputRequiredPayload.questions.first?.choices, ["Fast", "Scenic"])
        XCTAssertFalse(inputRequiredPayload.questions.first?.allowsMultiple == true)
        XCTAssertEqual(result.finalResponse, "Two questions")
    }

    func test_callAgent_polledTurnThatNeverSettles_timesOutWithTheTaskStillWorking() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        let running = #"{"task": \#(A2AFixtures.taskResult("working", artifactText: "Working"))}"#
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(running)))
        let polled = A2AFixtures.taskResult("working", artifactText: "Working")
        for _ in 0..<900 {
            transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(polled)))
        }

        // When
        let result = await callResult(repository)

        // Then
        XCTAssertEqual(result.taskId, A2AFixtures.taskID)
        XCTAssertEqual(result.state, .working)
        XCTAssertEqual(result.error?.code, "timeout")
        XCTAssertNil(result.finalResponse)
        XCTAssertTrue(result.openInAgentChat)
    }

    func test_callAgent_unreachableAgent_failsWithNetworkError() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        transport.respond(to: "SendMessage", with: .failure(URLError(.notConnectedToInternet)))

        // When
        let result = await callResult(repository)

        // Then
        XCTAssertEqual(result.state, .failed)
        XCTAssertEqual(result.error?.code, "network")
    }

    func test_callAgent_agentRefusesTheMessage_reportsTheAgentError() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.failure(code: -32005)))

        // When / Then
        await assertThrowsEqual(try await repository.sendMessage(Self.request), .contentTypeNotSupported)
        let error = A2AToolError(a2a: .contentTypeNotSupported)
        let contentType = A2AError.contentTypeNotSupported
        XCTAssertEqual(
            error,
            .agentReported(code: "contentTypeNotSupported", message: contentType.localizedDescription)
        )
    }

    // MARK: - Tests — Status and cancel over the transport

    func test_taskStatus_completedTaskWithFiles_mapsArtifactsAndSurfaces() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        let artifactParts = ##"""
          [
          {"text": "Hello", "mediaType": "text/plain"},
          {"url": "https://files.example.com/map.png", "filename": "map.png", "mediaType": "image/png"},
          {"raw": "SGVsbG8=", "filename": "notes.txt", "mediaType": "text/plain"},
          {"data": [
            {"version": "1.0", "createSurface": {"surfaceId": "surface-1", "catalogId": "catalog-1"}}
          ], "mediaType": "application/a2ui+json", "metadata": {"mimeType": "application/a2ui+json"}}
          ]
          """##
        transport.respond(
            to: "GetTask",
            with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed", artifactParts: artifactParts)))
        )

        // When
        let task = try await repository.getTask(id: A2AFixtures.taskID, historyLength: nil)
        let result = A2AToolResult(task: task)

        // Then
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.finalResponse, "Hello")
        XCTAssertEqual(result.artifacts.count, 1)
        let artifactResult = try XCTUnwrap(result.artifacts.first)
        XCTAssertEqual(artifactResult.artifactId, "artifact-uuid")
        XCTAssertEqual(artifactResult.name, "Report")
        XCTAssertEqual(artifactResult.files.count, 2)
        XCTAssertEqual(artifactResult.files.first?.url, "https://files.example.com/map.png")
        XCTAssertEqual(artifactResult.files.last?.base64, Data("Hello".utf8).base64EncodedString())
        XCTAssertEqual(result.a2uiSurfaces.count, 1)
        XCTAssertEqual(result.a2uiSurfaces.first?.surfaceIDs, ["surface-1"])
    }

    func test_taskStatus_getTaskAnswersTheResultOfTheTaskAsItStands() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("working"))))

        // When
        let task = try await repository.getTask(id: A2AFixtures.taskID, historyLength: nil)
        let result = A2AToolResult(task: task)

        // Then
        XCTAssertEqual(result.taskId, A2AFixtures.taskID)
        XCTAssertEqual(result.contextId, A2AFixtures.contextID)
        XCTAssertEqual(result.state, .working)
        XCTAssertTrue(result.openInAgentChat)
        XCTAssertNil(result.error)
        let envelope = try XCTUnwrap(transport.requests(for: "GetTask").first?.envelope)
        XCTAssertEqual(envelope.stringParameter("id"), A2AFixtures.taskID)
    }

    func test_cancelTask_runningTask_reportsCancelledWithTheStateItLeft() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("canceled"))))

        // When
        let task = try await repository.cancelTask(id: A2AFixtures.taskID)
        let output = A2ACancelTaskOutput(task: task)

        // Then
        XCTAssertTrue(output.cancelled)
        XCTAssertEqual(output.state, .cancelled)
    }

    func test_cancelTask_taskThatAlreadyFinished_reportsNotCancelledWithItsState() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed"))))

        // When
        let task = try await repository.cancelTask(id: A2AFixtures.taskID)
        let output = A2ACancelTaskOutput(task: task)

        // Then
        XCTAssertFalse(output.cancelled)
        XCTAssertEqual(output.state, .completed)
    }

    func test_cancelTask_refusalMapsToTheAgentReportedError() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.failure(code: -32002)))

        // When
        await assertThrowsEqual(try await repository.cancelTask(id: A2AFixtures.taskID), .taskNotCancelable)

        // Then
        let notCancelable = A2AError.taskNotCancelable
        XCTAssertEqual(
            A2AToolError(a2a: .taskNotCancelable),
            .agentReported(code: "taskNotCancelable", message: notCancelable.localizedDescription)
        )
    }

    // MARK: - Private

    static var request: A2ASendRequest {
        A2ASendRequest(A2AMessage(messageID: "m1", contextID: "c1", text: "Hello"))
    }

    func makeRepository(streaming: Bool) -> A2AClientRepository {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: A2AFixtures.tenant,
            supportsStreaming: streaming
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        return A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
    }

    /// Starts a turn and folds it; a turn the repository refuses to start is a failed result.
    func callResult(_ repository: A2AClientRepository) async -> A2AToolResult {
        do {
            let stream = try await repository.startTurn(Self.request)
            return A2AToolResult.fold(await Self.collect(stream))
        } catch {
            return A2AToolResult(error: error, taskId: A2AFixtures.taskID, contextId: A2AFixtures.contextID)
        }
    }

    static func collect(_ stream: A2ATurnStream) async -> [A2ATurnEvent] {
        var events: [A2ATurnEvent] = []
        for await event in stream.events { events.append(event) }
        return events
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
}

//
//  A2AToolResultTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// What `A2AToolResult` reports as the agent's answer, for a folded turn and for a task read as it
/// stands, and how the tool inputs refuse malformed arguments.
@MainActor
final class A2AToolResultTests: XCTestCase {
    // MARK: - Tests — Final response

    func test_finalResponse_continuedTurn_leavesOutHistoryAndReasoning() {
        // Given
        let task = Self.task(
            .completed,
            history: [
                Self.message("u1", .user, "Plan a route"),
                Self.message("a1", .agent, "Where to?"),
                Self.message("u2", .user, "Berlin")
            ],
            artifacts: [Self.artifact([Self.text("Comparing roads.", isThought: true), Self.text("Take the A9.")])]
        )

        for result in Self.results(for: task) {
            // Then
            XCTAssertEqual(result.finalResponse, "Take the A9.")
            XCTAssertEqual(result.artifacts.map(\.text), ["Take the A9."])
            XCTAssertEqual(result.artifacts.map(\.artifactId), ["artifact-1"])
        }
    }

    func test_finalResponse_continuedTurnWithoutAnAnswer_isAbsent() {
        // Given
        let task = Self.task(.completed, history: [
            Self.message("a1", .agent, "Where to?"),
            Self.message("u2", .user, "Berlin")
        ])

        // When / Then
        for result in Self.results(for: task) { XCTAssertNil(result.finalResponse) }
    }

    func test_finalResponse_completedWithMessagesOnly_isTheLastAgentMessageWithoutItsReasoning() {
        // Given
        let status = Self.message("a2", .agent, parts: [
            Self.text("The user wants speed.", isThought: true), Self.text("Take the A9.")
        ])
        let task = Self.task(
            .completed, message: status,
            history: [Self.message("u1", .user, "Berlin"), Self.message("a1", .agent, "Looking it up")]
        )

        // When / Then
        for result in Self.results(for: task) { XCTAssertEqual(result.finalResponse, "Take the A9.") }
    }

    func test_finalResponse_finishedWithAnEarlierArtifact_endsWithTheClosingMessage() {
        for state in [A2ATaskState.completed, .canceled] {
            // Given: the first turn left the artifact and asked; the second one only answered.
            let task = Self.task(
                state, message: Self.message("a2", .agent, "Booked for 3pm"),
                history: [
                    Self.message("u1", .user, "Book a table"), Self.message("a1", .agent, "What time?"),
                    Self.message("u2", .user, "3pm")
                ],
                artifacts: [Self.artifact([Self.text("Draft")])]
            )

            // When / Then
            for result in Self.results(for: task) {
                XCTAssertEqual(result.finalResponse, "Draft\n\nBooked for 3pm")
                XCTAssertEqual(result.artifacts.map(\.text), ["Draft"])
            }
        }
    }

    func test_finalResponse_closingMessageThatRepeatsAnArtifact_isReportedOnce() {
        for repeated in ["Take the A9.", "Berlin\n\nTake the A9."] {
            // Given
            let task = Self.task(
                .completed, message: Self.message("a1", .agent, repeated),
                artifacts: [
                    Self.artifact([Self.text("Berlin")], id: "city"),
                    Self.artifact([Self.text("Take the A9.\n")], id: "route")
                ]
            )

            // When / Then
            for result in Self.results(for: task) {
                XCTAssertEqual(result.finalResponse, "Berlin\n\nTake the A9.")
            }
        }
    }

    func test_finalResponse_waitingOrFailedTask_isTheStatusMessageBesideTheArtifact() {
        for state in [A2ATaskState.inputRequired, .failed] {
            // Given
            let task = Self.task(
                state, message: Self.message("a1", .agent, "Which city?"),
                artifacts: [Self.artifact([Self.text("Draft")])]
            )

            // When / Then
            for result in Self.results(for: task) {
                XCTAssertEqual(result.finalResponse, "Which city?")
                XCTAssertEqual(result.artifacts.map(\.text), ["Draft"])
            }
        }
    }

    func test_finalResponse_workingTask_isAbsentAndTheArtifactIsKept() {
        // Given
        let task = Self.task(
            .working, message: Self.message("a1", .agent, "Looking it up"),
            artifacts: [Self.artifact([Self.text("Draft")])]
        )

        // When / Then
        for result in Self.results(for: task) {
            XCTAssertNil(result.finalResponse)
            XCTAssertEqual(result.artifacts.map(\.text), ["Draft"])
        }
    }

    // MARK: - Tests — Fold

    func test_fold_filesAndData_stayWithTheirArtifactAndAreNotRepeated() {
        // Given
        let link = A2APart.file(A2AFilePart(
            content: .url("https://files.example.com/map.png"), filename: "map.png",
            mediaType: "image/png", metadata: [:]
        ))
        let data = A2APart.data(A2ADataPart(
            data: .object(["city": .string("Berlin")]), mediaType: "application/json", metadata: [:]
        ))
        let toolCall = A2APart.data(A2ADataPart(
            data: .object(["id": .string("call-1"), "name": .string("search")]), mediaType: "application/json",
            metadata: [KagentTurnEventMapper.partTypeKey: .string("function_call")]
        ))
        // `ask_user` answers its call at once to say that it waits, which the chat does not show.
        let waitingResult = A2APart.data(A2ADataPart(
            data: .object([
                "id": .string("call-2"), "name": .string("ask_user"),
                "response": .object(["status": .string("pending")])
            ]),
            mediaType: "application/json",
            metadata: [KagentTurnEventMapper.partTypeKey: .string("function_response")]
        ))
        let parts = [Self.text("Map"), link, data]
        var mapper = A2ATurnEventMapper.Turn()

        // When
        var events = mapper.events(for: Self.task(.working, artifacts: [Self.artifact(parts, id: "maps/1#a")]))
        events += mapper.events(for: Self.task(.completed, artifacts: [
            Self.artifact(parts + [Self.text(" of Berlin")], id: "maps/1#a"),
            Self.artifact([toolCall, waitingResult], id: "calls")
        ]))
        let result = A2AToolResult.fold(events)

        // Then
        XCTAssertEqual(result.artifacts.count, 1)
        XCTAssertEqual(result.artifacts.first?.artifactId, "maps/1#a")
        XCTAssertEqual(result.artifacts.first?.text, "Map of Berlin")
        XCTAssertEqual(result.artifacts.first?.files.map(\.filename), ["map.png"])
        XCTAssertEqual(result.artifacts.first?.data, [#"{"city":"Berlin"}"#])
    }

    func test_fold_repeatedA2UIBatch_isReportedOnce() {
        // Given
        let batch = A2UIBatch(id: "a/a2ui/0", messages: [Data("{}".utf8)], surfaceIDs: ["s1"], deletedSurfaceIDs: [])

        // When
        let result = A2AToolResult.fold([.a2ui(batch), .a2ui(batch)])

        // Then
        XCTAssertEqual(result.a2uiSurfaces.map(\.id), ["a/a2ui/0"])
    }

    func test_fold_directReply_keepsTheContextAndNamesNoTask() {
        // Given
        let reply = Self.message("reply-1", .agent, "Hi.")
        var mapper = A2ATurnEventMapper.Turn()
        let streamed = mapper.events(forMessage: reply) + mapper.streamEnded()
        let polled: [A2ATurnEvent] = [.message(reply), .finished(.completed)]

        for events in [streamed, polled] {
            // When
            let result = A2AToolResult.fold(events)

            // Then
            XCTAssertEqual(result.taskId, "")
            XCTAssertEqual(result.contextId, "ctx-1")
            XCTAssertEqual(result.state, .completed)
            XCTAssertEqual(result.finalResponse, "Hi.")
        }
    }

    func test_fold_failedTurn_keepsTheTaskAndArtifactWithoutAFinalResponse() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        let events = mapper.events(for: Self.task(.working, artifacts: [Self.artifact([Self.text("Draft")])]))

        // When
        let result = A2AToolResult.fold(events + [.failed(.transportFailure)])

        // Then
        XCTAssertEqual(result.taskId, "task-1")
        XCTAssertEqual(result.contextId, "ctx-1")
        XCTAssertEqual(result.error?.code, "network")
        XCTAssertNil(result.finalResponse)
        XCTAssertEqual(result.artifacts.map(\.text), ["Draft"])
    }

    // MARK: - Tests — Malformed arguments

    func test_callAgentInput_malformedArguments_areInvalidArgumentsNamingTheField() {
        // Given
        let cases: [(json: String, argument: String?)] = [
            ("not json", nil),
            ("[]", nil),
            (#"{"message": "Hello"}"#, "agentId"),
            (#"{"agentId": "a", "message": "  "}"#, "message"),
            (#"{"agentId": 7, "message": "Hello"}"#, "agentId"),
            (#"{"agentId": "a", "message": "Hello", "wait": "later"}"#, "wait"),
            (#"{"agentId": "a", "message": "Hello", "timeoutSeconds": 0}"#, "timeoutSeconds"),
            (#"{"agentId": "a", "message": "Hello", "timeoutSeconds": "5"}"#, "timeoutSeconds")
        ]

        for (json, argument) in cases {
            // When / Then
            assertInvalidArguments(A2ACallAgentInput.self, json, argument)
        }
    }

    func test_taskInput_missingOrBlankTaskID_isInvalidArguments() {
        // When / Then
        assertInvalidArguments(A2ATaskInput.self, "{}", "taskId")
        assertInvalidArguments(A2ATaskInput.self, #"{"taskId": ""}"#, "taskId")
    }

    // MARK: - Private

    /// The same task as `a2a_task_status` reads it and as a streamed turn folds it.
    private static func results(for task: A2ATask) -> [A2AToolResult] {
        var mapper = A2ATurnEventMapper.Turn()
        return [A2AToolResult(task: task), A2AToolResult.fold(mapper.events(for: task))]
    }

    private static func task(
        _ state: A2ATaskState, message: A2AMessage? = nil, history: [A2AMessage] = [], artifacts: [A2AArtifact] = []
    ) -> A2ATask {
        A2ATask(
            id: "task-1", contextID: "ctx-1",
            status: A2ATaskStatus(state: state, message: message, timestamp: nil),
            artifacts: artifacts, history: history, metadata: [:]
        )
    }

    private static func message(_ id: String, _ role: A2ARole, _ text: String) -> A2AMessage {
        message(id, role, parts: [Self.text(text)])
    }

    private static func message(_ id: String, _ role: A2ARole, parts: [A2APart]) -> A2AMessage {
        A2AMessage(
            messageID: id, contextID: "ctx-1", taskID: "", role: role, parts: parts,
            metadata: [:], extensions: [], referenceTaskIDs: []
        )
    }

    private static func artifact(_ parts: [A2APart], id: String = "artifact-1") -> A2AArtifact {
        A2AArtifact(artifactID: id, name: "", description: "", parts: parts, metadata: [:], extensions: [])
    }

    private static func text(_ text: String, isThought: Bool = false) -> A2APart {
        .text(A2ATextPart(
            text: text, mediaType: "text/plain",
            metadata: isThought ? [KagentTurnEventMapper.thoughtKey: .bool(true)] : [:]
        ))
    }

    private func assertInvalidArguments<Input: Decodable>(
        _ type: Input.Type, _ json: String, _ argument: String?,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try JSONDecoder().decode(type, from: Data(json.utf8)), file: file, line: line) { error in
            XCTAssertEqual(
                A2AToolError(error), .invalidArguments(argument: argument), json, file: file, line: line
            )
            let result = A2AToolResult(error: error)
            XCTAssertEqual(result.error?.code, "invalidArguments", file: file, line: line)
        }
    }
}

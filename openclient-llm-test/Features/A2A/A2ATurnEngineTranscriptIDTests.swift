//
//  A2ATurnEngineTranscriptIDTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The identity of an agent chat's rows: a stream and a reloaded task name a row the same, an id
/// names its task, and two tasks that reuse an artifact id keep their own rows.
@MainActor
final class A2ATurnEngineTranscriptIDTests: XCTestCase {
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")

    // MARK: - Tests

    func test_load_twoTasksReusingAnArtifactID_keepTheirOwnRows_andBothRepliesRender() async throws {
        // Given: two tasks of one context whose agents both sent `artifact-1`.
        let repository = ScriptedA2ARepository()
        repository.willLoad(tasks: [
            KagentTurnFixtures.task(
                state: .completed, taskID: "task-1",
                artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("First reply")])],
                contextID: "context-1"
            ),
            KagentTurnFixtures.task(
                state: .completed, taskID: "task-2",
                artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("Second reply")])],
                contextID: "context-1"
            ),
        ], for: "context-1")
        let sut = makeSUT(repository)

        // When
        let transcript = try await sut.loadA2ATranscript(contextID: "context-1", repository: repository)
        sut.load(transcript.entries)

        // Then: each reply is its own row, named by its task, and each renders.
        XCTAssertEqual(sut.blocks.map(\.id), ["task-1/artifact-1", "task-2/artifact-1"])
        XCTAssertEqual(sut.blocks.map(\.text), ["First reply", "Second reply"])
        let rendered = AgentChatFeed.items(for: sut.blocks).compactMap { item -> String? in
            guard case .block(let block, _) = item else { return nil }
            return block.text
        }
        XCTAssertEqual(rendered, ["First reply", "Second reply"])
    }

    func test_storedTranscript_namesThinkingToolsAndSurfacesByTask() {
        // Given: a task whose artifact holds a thought, a tool call, and an A2UI batch.
        let artifact = KagentTurnFixtures.artifact([
            KagentTurnFixtures.thoughtPart("Weighing it"),
            KagentTurnFixtures.toolPart(type: "function_call", name: "get_weather", payload: #"{"city":"Paris"}"#),
            KagentTurnFixtures.a2uiPart([KagentTurnFixtures.createSurface("s1")]),
        ])

        // When
        let task = KagentTurnFixtures.task(state: .completed, artifacts: [artifact])
        let entries = KagentTurnEventMapper.entries(for: task)

        // Then
        XCTAssertEqual(entries.map(\.id), [
            "task-1/artifact-1/thought", "task-1/artifact-1/1", "task-1/artifact-1/a2ui/2",
        ])
    }

    func test_snapshotAfterStreaming_landsOnTheRowsTheStreamMade() {
        // Given: a stream that brought a tool call and a reply, and the task as the server stored it.
        let parts = [
            KagentTurnFixtures.toolPart(type: "function_call", name: "get_weather", payload: #"{"city":"Paris"}"#),
            KagentTurnFixtures.textPart("It is 18."),
        ]
        let task = KagentTurnFixtures.task(
            state: .completed, taskID: "task-7",
            artifacts: [KagentTurnFixtures.artifact(parts)]
        )
        let sut = makeSUT(ScriptedA2ARepository())
        sut.beginTurn(taskID: "task-7")
        var turn = A2ATurnEventMapper.Turn()
        for update in [KagentTurnFixtures.artifactUpdate([parts[0]], taskID: "task-7", append: true),
                       KagentTurnFixtures.artifactUpdate([parts[1]], taskID: "task-7", append: true)] {
            for event in turn.events(for: update) {
                for mapped in A2ATask.agentEvents(from: event, taskID: "task-7") { sut.apply(mapped) }
            }
        }
        XCTAssertEqual(sut.blocks.map(\.id), ["task-7/artifact-1/0", "task-7/artifact-1"])

        // When: a stream attached to again opens on a snapshot that repeats what the first brought.
        var attached = A2ATurnEventMapper.Turn()
        for event in attached.events(for: task) {
            for mapped in A2ATask.agentEvents(from: event, taskID: "task-7") { sut.apply(mapped) }
        }

        // Then: nothing is doubled, and a reloaded transcript names the same rows.
        XCTAssertEqual(sut.blocks.map(\.id), ["task-7/artifact-1/0", "task-7/artifact-1"])
        let stored = KagentTurnEventMapper.entries(for: task).map(\.id)
        XCTAssertEqual(Set(stored), ["task-7/artifact-1", "task-7/artifact-1/0"])
    }

    func test_agentEvents_scopeIDsToTheTask_afterItStarted_andKeepBareIDsBefore() {
        // Given
        let taskID = "task-7"

        // Then: before a frame named the task, the id stays as the server gave it.
        XCTAssertEqual(
            A2ATask.agentEvents(from: .textReplaced(id: "a", text: "Hi"), taskID: nil),
            [.textReplaced(id: "a", text: "Hi")]
        )
        XCTAssertEqual(
            A2ATask.agentEvents(from: .textReplaced(id: "a", text: "Hi")),
            [.textReplaced(id: "a", text: "Hi")]
        )
        XCTAssertEqual(
            A2ATask.agentEvents(from: .thoughtAppended(id: "a/thought", text: "Hmm"), taskID: taskID),
            [.thoughtAppended(id: "task-7/a/thought", text: "Hmm")]
        )
        let call = KagentTurnFixtures.toolPart(type: "function_call", name: "n", payload: "{}")
        XCTAssertEqual(
            A2ATask.agentEvents(from: .part(id: "a/0", part: call), taskID: taskID).map(\.id),
            ["task-7/a/0"]
        )
    }

    func test_agentTurnStream_scopesWhatFollowsTheTaskStartedEvent() async {
        // Given: a stream whose first event names the task.
        let stream = A2ATurnStream { continuation in
            continuation.yield(.taskStarted(id: "task-7", contextID: "context-1"))
            continuation.yield(.textReplaced(id: "a", text: "Hi"))
            continuation.yield(.toolCall(AgentToolActivity(id: "a/0", callID: "c", name: "n", arguments: "{}")))
            continuation.yield(
                .a2ui(A2UIBatch(id: "a/a2ui/1", messages: [Data("[]".utf8)], surfaceIDs: ["s1"]))
            )
        }

        // When
        var received: [AgentTurnEvent] = []
        for await event in A2ATask.agentTurnStream(from: stream).events { received.append(event) }

        // Then
        XCTAssertEqual(received.map(\.id), ["task-7", "task-7/a", "task-7/a/0", "task-7/a/a2ui/1"])
    }

    func test_apply_keepsAnEventThatNamedNoTask_underItsBareID() {
        // Given: an event that reached the engine before any frame named a task.
        let sut = makeSUT(ScriptedA2ARepository())
        sut.beginTurn()

        // When
        sut.apply(.textReplaced(id: "a", text: "Hi"))

        // Then
        XCTAssertEqual(sut.blocks.map(\.id), ["a"])
    }

    // MARK: - Helpers

    private func makeSUT(_ repository: ScriptedA2ARepository) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent,
            a2aRepository: repository,
            settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository()
        )
    }
}

private extension AgentTranscriptEntry {
    var id: String {
        switch self {
        case .message(let id, _, _, _, _): id
        case .thought(let id, _): id
        case .tool(let activity): activity.id
        case .a2ui(let batch): batch.id
        case .turnEnded(let id, _): id
        case .questionAsked: ""
        case .turnRunning: ""
        }
    }
}

private extension AgentTurnEvent {
    var id: String {
        switch self {
        case .taskStarted(let id, _): id
        case .textAppended(let id, _), .textReplaced(let id, _): id
        case .thoughtAppended(let id, _), .thoughtReplaced(let id, _): id
        case .toolCall(let activity), .toolResult(let activity): activity.id
        case .a2ui(let batch): batch.id
        case .stateChanged, .statusTimestamp, .questionAsked, .usageReported, .finished, .failed: ""
        }
    }
}

//
//  A2ATurnEventMapperTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2ATurnEventMapperTests: XCTestCase {
    // MARK: - Tests — Snapshots

    func test_events_forTaskSnapshot_namesTaskStateTimeAndContentOnce() {
        // Given
        let task = Self.task(state: .completed, artifacts: [Self.artifact(text: "Hello")], history: true)
        var mapper = A2ATurnEventMapper.Turn()

        // When
        let events = mapper.events(for: task)

        // Then
        XCTAssertEqual(events, [
            .taskStarted(id: Self.taskID, contextID: Self.contextID),
            .message(Self.message(id: "user-1", text: "Hi")),
            .stateChanged(.completed),
            .statusTimestamp(Self.timestamp),
            .textReplaced(id: Self.artifactID, text: "Hello"),
            .finished(.completed)
        ])
        XCTAssertTrue(mapper.isFinished)
    }

    func test_events_forTaskSnapshot_seenAgain_repeatsNothing() {
        // Given
        let task = Self.task(state: .working, artifacts: [Self.artifact(text: "Hello")], history: true)
        var mapper = A2ATurnEventMapper.Turn()
        _ = mapper.events(for: task)

        // When
        let events = mapper.events(for: task)

        // Then
        XCTAssertEqual(events, [])
        XCTAssertFalse(mapper.isFinished)
    }

    func test_events_forTaskSnapshot_runningTask_doesNotFinish() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()

        // When
        let events = mapper.events(for: Self.task(state: .working))

        // Then
        XCTAssertEqual(
            events, [
                .taskStarted(id: Self.taskID, contextID: Self.contextID),
                .stateChanged(.working),
                .statusTimestamp(Self.timestamp)
            ]
        )
        XCTAssertFalse(mapper.isFinished)
    }

    func test_events_forTaskSnapshot_taskThatWaitsForTheUser_finishesTheTurn() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()

        // When
        let events = mapper.events(for: Self.task(state: .inputRequired, statusMessage: true))

        // Then
        XCTAssertEqual(events.last, .finished(.inputRequired))
        XCTAssertTrue(mapper.isFinished)
        XCTAssertEqual(events[1], .message(Self.message(id: "status-1", text: "Where to?")))
    }

    func test_events_forTaskSnapshot_fileAndDataParts_areToldOnceById() {
        // Given
        let parts: [A2APart] = [
            .file(A2AFilePart(
                content: .url("https://example.com/a.png"), filename: "a.png", mediaType: "image/png", metadata: [:]
            )),
            .data(A2ADataPart(data: .number(1), mediaType: "application/json", metadata: [:]))
        ]
        let artifact = A2AArtifact(
            artifactID: Self.artifactID, name: "", description: "", parts: parts, metadata: [:], extensions: []
        )
        var mapper = A2ATurnEventMapper.Turn()

        // When
        let events = mapper.events(for: Self.task(state: .working, artifacts: [artifact]))

        // Then
        XCTAssertEqual(events.suffix(2), [
            .part(id: "\(Self.artifactID)/0", part: parts[0]),
            .part(id: "\(Self.artifactID)/1", part: parts[1])
        ])
    }

    // MARK: - Tests — Updates

    func test_events_forArtifactUpdate_appending_addsToWhatWasTold() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        _ = mapper.events(for: Self.task(state: .working, artifacts: [Self.artifact(text: "Hello")]))

        // When
        let events = mapper.events(for: Self.update(text: " world", appends: true))

        // Then
        XCTAssertEqual(events, [.textAppended(id: Self.artifactID, text: " world")])
    }

    func test_events_forArtifactUpdate_replacingAndUnchanged_saysNothing() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        _ = mapper.events(for: Self.task(state: .working, artifacts: [Self.artifact(text: "Hello")]))

        // When
        let events = mapper.events(for: Self.update(text: "Hello", appends: false))

        // Then
        XCTAssertEqual(events, [])
    }

    func test_events_forArtifactUpdate_replacingWithNewText_replacesTheBlock() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        _ = mapper.events(for: Self.task(state: .working, artifacts: [Self.artifact(text: "Hello")]))

        // When
        let events = mapper.events(for: Self.update(text: "Hello, world", appends: false))

        // Then
        XCTAssertEqual(events, [.textReplaced(id: Self.artifactID, text: "Hello, world")])
    }

    func test_events_forArtifactUpdate_namesTheTaskFirst() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()

        // When
        let events = mapper.events(for: Self.update(text: "Hi", appends: false))

        // Then
        XCTAssertEqual(events.first, .taskStarted(id: Self.taskID, contextID: Self.contextID))
    }

    func test_statusEvents_firstFrameOfATurn_namesTheTaskOnce() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        let status = A2ATaskStatus(state: .working, message: nil, timestamp: nil)

        // When
        let first = mapper.statusEvents(status, taskID: Self.taskID, contextID: Self.contextID)
        let second = mapper.statusEvents(status, taskID: Self.taskID, contextID: Self.contextID)

        // Then
        XCTAssertEqual(first, [.taskStarted(id: Self.taskID, contextID: Self.contextID), .stateChanged(.working)])
        XCTAssertEqual(second, [])
    }

    func test_statusEvents_unchangedStateAndTime_saysNothing() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        let status = A2ATaskStatus(state: .working, message: nil, timestamp: Self.timestamp)
        _ = mapper.statusEvents(status)

        // When
        let events = mapper.statusEvents(status)

        // Then
        XCTAssertEqual(events, [])
    }

    // MARK: - Tests — End of stream

    func test_streamEnded_taskThatDidNotSettle_finishesInItsLastState() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        _ = mapper.events(for: Self.task(state: .working))

        // When
        let events = mapper.streamEnded()

        // Then
        XCTAssertEqual(events, [.finished(.working)])
    }

    func test_streamEnded_taskThatSettled_addsNothing() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        _ = mapper.events(for: Self.task(state: .completed))

        // Then
        XCTAssertEqual(mapper.streamEnded(), [])
    }

    func test_streamEnded_directReply_finishesCompleted() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        let reply = Self.message(id: "agent-1", text: "Hi.")

        // When
        let events = mapper.events(forMessage: reply)

        // Then
        XCTAssertEqual(events, [.taskStarted(id: "agent-1", contextID: Self.contextID), .message(reply)])
        XCTAssertEqual(mapper.streamEnded(), [.finished(.completed)])
    }

    func test_streamEnded_beforeAnyFrame_failsTheTurn() {
        // Given: a stream that closed cleanly before its first frame.
        var mapper = A2ATurnEventMapper.Turn()

        // When / Then
        XCTAssertEqual(mapper.streamEnded(), [.failed(.transportFailure)])
    }

    func test_events_forMessage_sameMessageSeenTwice_isToldOnce() {
        // Given
        var mapper = A2ATurnEventMapper.Turn()
        let reply = Self.message(id: "agent-1", text: "Hi.")

        // When
        let events = mapper.events(forMessage: reply) + mapper.events(forMessage: reply)

        // Then
        XCTAssertEqual(events, [.taskStarted(id: "agent-1", contextID: Self.contextID), .message(reply)])
    }

    // MARK: - Fixtures

    private static let taskID = "task-uuid"
    private static let contextID = "context-uuid"
    private static let artifactID = "artifact-uuid"
    private static let timestamp = Date(timeIntervalSince1970: 1_761_643_800)

    private static func message(id: String, text: String) -> A2AMessage {
        A2AMessage(messageID: id, contextID: "context-uuid", text: text)
    }

    private static func artifact(text: String) -> A2AArtifact {
        A2AArtifact(
            artifactID: artifactID, name: "", description: "",
            parts: [.text(A2ATextPart(text: text, mediaType: "text/plain", metadata: [:]))],
            metadata: [:], extensions: []
        )
    }

    private static func update(text: String, appends: Bool) -> A2AArtifactUpdate {
        A2AArtifactUpdate(
            taskID: taskID, contextID: "context-uuid", artifact: artifact(text: text), appends: appends,
            isLastChunk: false, metadata: [:]
        )
    }

    private static func task(
        state: A2ATaskState, artifacts: [A2AArtifact] = [], history: Bool = false, statusMessage: Bool = false
    ) -> A2ATask {
        A2ATask(
            id: taskID,
            contextID: "context-uuid",
            status: A2ATaskStatus(
                state: state,
                message: statusMessage ? message(id: "status-1", text: "Where to?") : nil,
                timestamp: timestamp
            ),
            artifacts: artifacts,
            history: history ? [message(id: "user-1", text: "Hi")] : [],
            metadata: [:]
        )
    }
}

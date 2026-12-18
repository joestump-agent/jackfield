//
//  KagentTurnMetadataTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
import XCTest
@testable import openclient_llm

/// What `KagentTurnEventMapper` reads from kagent's A2A metadata: where a message sits on the
/// session's timeline, and the tokens a turn used.
@MainActor
final class KagentTurnMetadataTests: XCTestCase {
    // MARK: - Properties

    /// 2026-12-15T19:37:04Z.
    private let instant = Date(timeIntervalSince1970: 1_797_363_424)
    private let callUsage = TokenUsage(promptTokens: 1428, completionTokens: 8, totalTokens: 1436)
    private let taskUsage = TokenUsage(promptTokens: 2900, completionTokens: 20, totalTokens: 2920)

    private var callUsageMetadata: Google_Protobuf_Struct {
        KagentTurnFixtures.metadata([
            KagentTurnEventMapper.artifactUsageKey: KagentTurnFixtures.artifactUsage(
                prompt: 1428, candidates: 8, total: 1436
            )
        ])
    }

    /// The turn's usage, timed from the moment its task was created to the moment its state was stamped.
    private var timedTaskUsage: TokenUsage {
        TokenUsage(promptTokens: 2900, completionTokens: 20, totalTokens: 2920, generationSeconds: 11)
    }

    private var taskUsageMetadata: Google_Protobuf_Struct {
        KagentTurnFixtures.metadata([
            KagentTurnEventMapper.taskUsageKey: KagentTurnFixtures.taskUsage(input: 2900, output: 20, total: 2920)
        ])
    }

    /// 2026-12-15T19:36:58Z, as kagent writes when it created a task.
    private static let createdAt = KagentTransportFixtures.text("2026-12-15T19:36:58Z")

    /// A usage metadata with the task's creation time added.
    private func withCreatedAt(_ metadata: Google_Protobuf_Struct) -> Google_Protobuf_Struct {
        var value = metadata
        value.fields[KagentTurnEventMapper.taskCreatedAtKey] = Self.createdAt
        return value
    }

    /// 2026-12-15T19:37:09Z: eleven seconds after the task was created.
    private static let reportedAt = Date(timeIntervalSince1970: 1_797_363_429)

    // MARK: - Times

    func test_date_rfc3339WithNanoseconds_isThatInstant() throws {
        // Given: the form kagent writes a timeline position in.
        let value = KagentTransportFixtures.text("2026-12-15T19:37:04.842137406Z")

        // When
        let date = try XCTUnwrap(KagentTurnEventMapper.date(value))

        // Then
        XCTAssertEqual(date.timeIntervalSince1970, instant.timeIntervalSince1970 + 0.842137406, accuracy: 0.001)
    }

    func test_date_withAnOffset_isTheSameInstant() {
        // Given
        let value = KagentTransportFixtures.text("2026-12-15T11:37:04-08:00")

        // When / Then
        XCTAssertEqual(KagentTurnEventMapper.date(value), instant)
    }

    func test_date_thatIsNotATime_isAbsent() {
        // Given
        let overlong = "2026-12-15T19:37:04." + String(repeating: "0", count: 80) + "Z"

        // When / Then
        XCTAssertNil(KagentTurnEventMapper.date(KagentTransportFixtures.text("yesterday")))
        XCTAssertNil(KagentTurnEventMapper.date(KagentTransportFixtures.text("")))
        XCTAssertNil(KagentTurnEventMapper.date(KagentTransportFixtures.text(overlong)))
        XCTAssertNil(KagentTurnEventMapper.date(Google_Protobuf_Value(numberValue: 1_797_363_424)))
        XCTAssertNil(KagentTurnEventMapper.date(nil))
    }

    // MARK: - Token usage

    func test_taskUsage_readsTheUsageExtension() {
        // When / Then
        XCTAssertEqual(KagentTurnEventMapper.taskUsage(in: taskUsageMetadata), taskUsage)
        XCTAssertNil(KagentTurnEventMapper.taskUsage(in: callUsageMetadata))
    }

    func test_artifactUsage_withoutATotal_addsThePromptAndTheReply() {
        // Given
        let metadata = KagentTurnFixtures.metadata([
            KagentTurnEventMapper.artifactUsageKey: KagentTransportFixtures.object([
                "promptTokenCount": Google_Protobuf_Value(numberValue: 100),
                "candidatesTokenCount": Google_Protobuf_Value(numberValue: 25)
            ])
        ])

        // When / Then
        XCTAssertEqual(
            KagentTurnEventMapper.artifactUsage(in: metadata),
            TokenUsage(promptTokens: 100, completionTokens: 25, totalTokens: 125)
        )
    }

    func test_usage_thatCountsNothingOrIsMalformed_isAbsent() {
        // Given
        let nothing = KagentTurnFixtures.taskUsage(input: 0, output: 0, total: 0)
        let negative = KagentTurnFixtures.taskUsage(input: -5, output: -1, total: -6)
        let notANumber = KagentTurnFixtures.taskUsage(input: .nan, output: .infinity, total: .nan)
        let notAnObject = KagentTransportFixtures.text("1436")

        // When / Then
        for value in [nothing, negative, notANumber, notAnObject] {
            let metadata = KagentTurnFixtures.metadata([KagentTurnEventMapper.taskUsageKey: value])
            XCTAssertNil(KagentTurnEventMapper.taskUsage(in: metadata))
        }
    }

    // MARK: - Generation time

    func test_turnSeconds_needsBothTimes_inOrder() {
        XCTAssertEqual(
            KagentTurnEventMapper.turnSeconds(from: instant, to: Self.reportedAt) ?? 0, 5, accuracy: 0.001
        )
        XCTAssertNil(KagentTurnEventMapper.turnSeconds(from: instant, to: instant), "a turn of no time has no rate")
        XCTAssertNil(KagentTurnEventMapper.turnSeconds(from: nil, to: instant))
        XCTAssertNil(KagentTurnEventMapper.turnSeconds(from: instant, to: nil))
        XCTAssertNil(KagentTurnEventMapper.turnSeconds(from: Self.reportedAt, to: instant))
    }

    func test_timed_usageWithoutATime_isTheUsageUntimed() {
        // When / Then
        XCTAssertEqual(KagentTurnEventMapper.timed(taskUsage, by: 11), timedTaskUsage)
        XCTAssertEqual(KagentTurnEventMapper.timed(taskUsage, by: nil), taskUsage)
        XCTAssertNil(KagentTurnEventMapper.timed(nil, by: 11))
    }

    // MARK: - Stream frames

    func test_stream_usageOfACall_isReportedOnce_andTheTaskTotalReplacesIt() throws {
        // Given: the reply's last chunk carries the usage of its model call, twice.
        var turn = KagentTurnEventMapper.Turn()
        let text = [KagentTurnFixtures.textPart("Hello")]
        let chunk = KagentTurnFixtures.artifactUpdate(text, lastChunk: true, metadata: callUsageMetadata)
        let first = turn.events(for: .message(chunk))
        let repeated = turn.events(for: .message(chunk))

        // When: the final task counts the whole turn, and a late chunk repeats the call's count.
        let final = turn.events(for: .message(KagentTurnFixtures.taskSnapshot(
            state: .completed,
            artifacts: [KagentTurnFixtures.artifact(text, id: "artifact-1", metadata: callUsageMetadata)],
            metadata: taskUsageMetadata
        )))
        let late = turn.events(for: .message(chunk))

        // Then
        XCTAssertTrue(first.contains(.usageReported(callUsage)))
        XCTAssertFalse(repeated.contains { Self.isUsage($0) })
        let total = try XCTUnwrap(final.firstIndex(of: .usageReported(taskUsage)))
        let end = try XCTUnwrap(final.firstIndex(of: .finished(.completed)))
        XCTAssertLessThan(total, end)
        XCTAssertFalse(late.contains { Self.isUsage($0) })
    }

    func test_stream_usageOnTheArtifactEvent_isReported() {
        // Given: the usage sits on the update rather than on its artifact.
        var turn = KagentTurnEventMapper.Turn()
        var response = KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.textPart("Hello")])
        guard case .artifactUpdate(var update)? = response.payload else { return XCTFail("Expected an update") }
        update.metadata = callUsageMetadata
        response.payload = .artifactUpdate(update)

        // When
        let events = turn.events(for: .message(response))

        // Then
        XCTAssertTrue(events.contains(.usageReported(callUsage)))
    }

    func test_stream_usageOnTheStatusUpdateThatEndsTheTurn_isReportedBeforeTheEnd() throws {
        // Given: kagent puts a task's total on the status update that ends the execution.
        var turn = KagentTurnEventMapper.Turn()
        var response = KagentTurnFixtures.statusUpdate(.completed)
        guard case .statusUpdate(var update)? = response.payload else { return XCTFail("Expected a status update") }
        update.metadata = taskUsageMetadata
        response.payload = .statusUpdate(update)

        // When
        let events = turn.events(for: .message(response))

        // Then
        let total = try XCTUnwrap(events.firstIndex(of: .usageReported(taskUsage)))
        let end = try XCTUnwrap(events.firstIndex(of: .finished(.completed)))
        XCTAssertLessThan(total, end)
    }

    func test_stream_taskUsage_isTimedByTheTurn() throws {
        // Given: the task says when it was created, and the update that ends it stamps its state.
        var turn = KagentTurnEventMapper.Turn()
        var response = KagentTurnFixtures.statusUpdate(.completed, timestamp: Self.reportedAt)
        guard case .statusUpdate(var update)? = response.payload else { return XCTFail("Expected an update") }
        update.metadata = withCreatedAt(taskUsageMetadata)
        response.payload = .statusUpdate(update)

        // When
        _ = turn.events(for: .message(KagentTurnFixtures.taskSnapshot(state: .working, metadata: withCreatedAt(
            KagentTurnFixtures.metadata([:])
        ))))
        let events = turn.events(for: .message(response))

        // Then
        XCTAssertEqual(events.first { Self.isUsage($0) }, .usageReported(timedTaskUsage))
        XCTAssertEqual(timedTaskUsage.tokensPerSecond ?? 0, Double(20) / 11, accuracy: 0.001)
    }

    func test_stream_taskUsage_withoutACreationTime_isReportedUntimed() {
        // Given: the stream never said when the task was created.
        var turn = KagentTurnEventMapper.Turn()
        var response = KagentTurnFixtures.statusUpdate(.completed, timestamp: Self.reportedAt)
        guard case .statusUpdate(var update)? = response.payload else { return XCTFail("Expected an update") }
        update.metadata = taskUsageMetadata
        response.payload = .statusUpdate(update)

        // When
        let events = turn.events(for: .message(response))

        // Then
        XCTAssertEqual(events.first { Self.isUsage($0) }, .usageReported(taskUsage))
    }

    func test_stream_usageOfACall_isNeverTimed() {
        // Given: a call's count arrives in a turn that already knows when it began.
        var turn = KagentTurnEventMapper.Turn()
        _ = turn.events(for: .message(KagentTurnFixtures.taskSnapshot(
            state: .working, metadata: withCreatedAt(KagentTurnFixtures.metadata([:]))
        )))

        // When
        let events = turn.events(for: .message(KagentTurnFixtures.artifactUpdate(
            [KagentTurnFixtures.textPart("Hello")], metadata: callUsageMetadata
        )))

        // Then: a call's span is not the turn's.
        XCTAssertEqual(events.first { Self.isUsage($0) }, .usageReported(callUsage))
    }

    // MARK: - Stored tasks

    func test_entries_datedMessages_keepTheirTimes_andTheLastReplyCarriesTheUsage() {
        // Given
        let task = KagentTurnFixtures.task(
            state: .completed,
            artifacts: [
                KagentTurnFixtures.artifact(
                    [KagentTurnFixtures.textPart("Looking")], id: "first",
                    metadata: KagentTurnFixtures.timeline("2026-12-15T19:37:01Z")
                ),
                KagentTurnFixtures.artifact([
                    KagentTurnFixtures.toolPart(type: "function_call", name: "search", payload: "{}")
                ], id: "tools"),
                KagentTurnFixtures.artifact(
                    [KagentTurnFixtures.textPart("Found it")], id: "reply",
                    metadata: KagentTurnFixtures.timeline("2026-12-15T19:37:04.842137406Z")
                )
            ],
            history: [KagentTurnFixtures.message(
                role: .user, id: "user-1", text: "Find it",
                metadata: KagentTurnFixtures.timeline("2026-12-15T19:36:58Z")
            )],
            metadata: taskUsageMetadata
        )

        // When
        let entries = KagentTurnEventMapper.entries(for: task)

        // Then
        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(entries.first, .message(
            id: "user-1", role: .user, text: "Find it", sentAt: Date(timeIntervalSince1970: 1_797_363_418)
        ))
        XCTAssertEqual(entries.dropFirst().first, .message(
            id: "first", role: .agent, text: "Looking", sentAt: Date(timeIntervalSince1970: 1_797_363_421)
        ))
        guard case .message("reply", .agent, "Found it", let sentAt?, let usage)? = entries.last else {
            return XCTFail("Expected the dated reply last, got \(String(describing: entries.last))")
        }
        XCTAssertEqual(sentAt.timeIntervalSince1970, instant.timeIntervalSince1970 + 0.842, accuracy: 0.001)
        XCTAssertEqual(usage, taskUsage)
    }

    func test_entries_undatedMessages_takeTheTimesOfTheirTask() {
        // Given: no timeline positions, only when the task was created and when it ended.
        var task = KagentTurnFixtures.task(
            state: .completed,
            artifacts: [KagentTurnFixtures.artifact(
                [KagentTurnFixtures.textPart("Found it")], id: "reply", metadata: callUsageMetadata
            )],
            history: [KagentTurnFixtures.message(role: .user, id: "user-1", text: "Find it")],
            metadata: KagentTurnFixtures.metadata([
                KagentTurnEventMapper.taskCreatedAtKey: KagentTransportFixtures.text("2026-12-15T19:36:58Z")
            ])
        )
        task.status.timestamp = Google_Protobuf_Timestamp(seconds: 1_797_363_429)

        // When
        let entries = KagentTurnEventMapper.entries(for: task)

        // Then: without a task total, the reply shows what its own call used, in the 11 seconds
        // the task took.
        XCTAssertEqual(entries, [
            .message(id: "user-1", role: .user, text: "Find it", sentAt: Date(timeIntervalSince1970: 1_797_363_418)),
            .message(
                id: "reply", role: .agent, text: "Found it",
                sentAt: Date(timeIntervalSince1970: 1_797_363_429),
                usage: TokenUsage(promptTokens: 1428, completionTokens: 8, totalTokens: 1436, generationSeconds: 11)
            )
        ])
    }

    func test_entries_taskUsage_isTimedByTheTurn() throws {
        // Given: a task total, and when the task was created and completed.
        let task = KagentTurnFixtures.task(
            state: .completed,
            artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("Found it")], id: "reply")],
            history: [KagentTurnFixtures.message(role: .user, id: "user-1", text: "Find it")],
            metadata: withCreatedAt(taskUsageMetadata),
            statusTimestamp: Self.reportedAt
        )

        // When
        let entries = KagentTurnEventMapper.entries(for: task)

        // Then
        guard case .message("reply", .agent, "Found it", _, let usage)? = entries.last else {
            return XCTFail("Expected the reply last, got \(String(describing: entries.last))")
        }
        XCTAssertEqual(usage, timedTaskUsage)
    }

    func test_entries_stillRunningTask_usageIsUntimed() {
        // Given: the task is running, so no status time has been stamped yet.
        let task = KagentTurnFixtures.task(
            state: .working,
            artifacts: [KagentTurnFixtures.artifact(
                [KagentTurnFixtures.textPart("Found it")], id: "reply", metadata: callUsageMetadata
            )],
            history: [KagentTurnFixtures.message(role: .user, id: "user-1", text: "Find it")],
            metadata: withCreatedAt(KagentTurnFixtures.metadata([:]))
        )

        // When
        let entries = KagentTurnEventMapper.entries(for: task)

        // Then
        XCTAssertEqual(entries.last, .turnRunning(taskID: KagentTurnFixtures.taskID))
        XCTAssertEqual(entries.dropLast().last, .message(id: "reply", role: .agent, text: "Found it", usage: callUsage))
    }

    func test_entries_withNoTimesAtAll_areUndated() {
        // Given
        let task = KagentTurnFixtures.task(
            state: .completed,
            artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("Found it")], id: "reply")],
            history: [KagentTurnFixtures.message(role: .user, id: "user-1", text: "Find it")]
        )

        // When / Then
        XCTAssertEqual(KagentTurnEventMapper.entries(for: task), [
            .message(id: "user-1", role: .user, text: "Find it"),
            .message(id: "reply", role: .agent, text: "Found it")
        ])
    }

    // MARK: - Private

    private static func isUsage(_ event: KagentTurnEvent) -> Bool {
        if case .usageReported = event { return true }
        return false
    }
}

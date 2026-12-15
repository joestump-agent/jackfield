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

    private var taskUsageMetadata: Google_Protobuf_Struct {
        KagentTurnFixtures.metadata([
            KagentTurnEventMapper.taskUsageKey: KagentTurnFixtures.taskUsage(input: 2900, output: 20, total: 2920)
        ])
    }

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

        // Then: without a task total, the reply shows what its own call used.
        XCTAssertEqual(entries, [
            .message(id: "user-1", role: .user, text: "Find it", sentAt: Date(timeIntervalSince1970: 1_797_363_418)),
            .message(
                id: "reply", role: .agent, text: "Found it",
                sentAt: Date(timeIntervalSince1970: 1_797_363_429), usage: callUsage
            )
        ])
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

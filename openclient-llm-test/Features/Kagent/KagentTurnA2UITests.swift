//
//  KagentTurnA2UITests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import SwiftProtobuf
import XCTest
@testable import openclient_llm

/// The A2UI A2A extension in `KagentTurnEventMapper`: the capabilities a message advertises,
/// and the A2UI data parts of a stream and of a stored task.
@MainActor
final class KagentTurnA2UITests: XCTestCase {
    // MARK: - Properties

    private let batch = KagentA2UIBatch(
        id: "artifact-1/a2ui/1",
        messages: [
            KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("example_surface")),
            KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.updateComponents("example_surface"))
        ],
        surfaceIDs: ["example_surface"]
    )

    // MARK: - Tests — renderer capabilities

    func test_a2uiRendererMetadata_isKeyedByVersionAndNamesTheCatalogs() throws {
        // Given
        let catalogIDs = ["https://example.com/a.json", "https://example.com/b.json"]

        // When
        let metadata = KagentTurnEventMapper.a2uiRendererMetadata(catalogIDs: catalogIDs)
        let json = try JSONSerialization.jsonObject(with: metadata.jsonUTF8Data()) as? [String: Any]

        // Then
        XCTAssertEqual(json?["a2uiRendererCapabilities"] as? NSDictionary, [
            "1.0": ["supportedCatalogIds": catalogIDs]
        ] as NSDictionary)
    }

    // MARK: - Tests — streaming

    func test_artifactWithTextAndA2UIParts_yieldsTheTextAndOneBatch() {
        // Given: a reply that says something and builds a surface in the same artifact.
        var turn = KagentTurnEventMapper.Turn()

        // When
        let events = turn.events(for: .message(KagentTurnFixtures.artifactUpdate([
            KagentTurnFixtures.textPart("Here is your dashboard."),
            KagentTurnFixtures.a2uiPart(Self.text(of: batch))
        ])))

        // Then: the frame named the task first.
        XCTAssertEqual(events, [
            .taskStarted(id: KagentTurnFixtures.taskID),
            .textReplaced(id: "artifact-1", text: "Here is your dashboard."),
            .a2ui(batch)
        ])
    }

    func test_a2UIBatch_thatCreatesNoSurface_isDeliveredWithoutSurfaceIDs() {
        // Given: an update to a surface an earlier batch made.
        var turn = KagentTurnEventMapper.Turn()
        let update = KagentTurnFixtures.updateComponents("example_surface")

        // When
        let events = turn.events(for: .message(KagentTurnFixtures.artifactUpdate([
            KagentTurnFixtures.a2uiPart([update])
        ])))

        // Then
        XCTAssertEqual(events, [.taskStarted(id: KagentTurnFixtures.taskID), .a2ui(KagentA2UIBatch(
            id: "artifact-1/a2ui/0",
            messages: [KagentTurnFixtures.a2uiJSON(update)],
            surfaceIDs: []
        ))])
    }

    func test_snapshot_repeatingAStreamedBatch_deliversItOnce_andARewrittenPartAgain() {
        // Given: the batch arrives in the stream.
        var turn = KagentTurnEventMapper.Turn()
        let messages = Self.text(of: batch)
        _ = turn.events(for: .message(KagentTurnFixtures.artifactUpdate([
            KagentTurnFixtures.a2uiPart(messages)
        ], artifactID: "a")))

        // When: the final task repeats the artifact, and another task rewrote the part.
        let repeated = turn.events(for: .message(KagentTurnFixtures.taskSnapshot(
            state: .completed,
            artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.a2uiPart(messages)], id: "a")]
        )))
        let rewritten = turn.events(for: .message(KagentTurnFixtures.artifactUpdate([
            KagentTurnFixtures.a2uiPart([KagentTurnFixtures.createSurface("other")])
        ], artifactID: "a")))

        // Then
        XCTAssertEqual(repeated, [.finished(.completed)])
        XCTAssertEqual(rewritten, [.a2ui(KagentA2UIBatch(
            id: "a/a2ui/0",
            messages: [KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("other"))],
            surfaceIDs: ["other"]
        ))])
    }

    // MARK: - Tests — parts that are not A2UI

    func test_dataPartsWithAnotherMIMETypeOrNoList_yieldNoBatch() {
        // Given: raw data, another MIME type, and an A2UI part whose data is an object.
        var turn = KagentTurnEventMapper.Turn()

        // When
        let events = turn.events(for: .message(KagentTurnFixtures.artifactUpdate([
            KagentTurnFixtures.dataPart(KagentTransportFixtures.text("raw")),
            KagentTurnFixtures.dataPart(KagentTransportFixtures.text("raw"), mimeType: "application/json"),
            KagentTurnFixtures.dataPart(
                KagentTransportFixtures.object(["version": KagentTransportFixtures.text("1.0")]),
                mimeType: KagentTurnEventMapper.a2uiMIMEType
            )
        ])))

        // Then: only the task was named.
        XCTAssertEqual(events, [.taskStarted(id: KagentTurnFixtures.taskID)])
    }

    func test_a2UIPart_leavesTextAndToolPartsAlone() {
        // Given: a tool call beside an A2UI part.
        var turn = KagentTurnEventMapper.Turn()
        let call = KagentTurnFixtures.toolPart(type: "function_call", name: "search", payload: "{}")
        let update = KagentTurnFixtures.updateComponents("example_surface")

        // When
        let events = turn.events(for: .message(KagentTurnFixtures.artifactUpdate([
            call, KagentTurnFixtures.a2uiPart([update])
        ])))

        // Then
        XCTAssertEqual(events.count, 3)
        guard case .toolCall(let activity)? = events.dropFirst().first, case .a2ui(let delivered)? = events.last else {
            return XCTFail("Expected a tool call and a batch, got \(events)")
        }
        XCTAssertEqual(activity.name, "search")
        XCTAssertEqual(delivered.id, "artifact-1/a2ui/1")
    }

    // MARK: - Tests — the bounds of a part

    func test_a2UIPart_holdingANonObjectMessage_keepsTheOthers() {
        // Given: a string beside two messages, as a malformed list arrives.
        var turn = KagentTurnEventMapper.Turn()
        let update = KagentTurnFixtures.updateComponents("example_surface")

        // When
        let events = turn.events(for: .message(KagentTurnFixtures.artifactUpdate([
            KagentTurnFixtures.a2uiPart(["not a message", KagentTurnFixtures.createSurface("s"), update])
        ])))

        // Then: the two objects are delivered in their order.
        XCTAssertEqual(events, [.taskStarted(id: KagentTurnFixtures.taskID), .a2ui(KagentA2UIBatch(
            id: "artifact-1/a2ui/0",
            messages: [
                KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("s")),
                KagentTurnFixtures.a2uiJSON(update)
            ],
            surfaceIDs: ["s"]
        ))])
    }

    func test_a2UIPart_pastTheMessageBound_dropsTheRest() throws {
        // Given: one message more than a part may hold.
        let messages = (0...KagentTurnEventMapper.maximumA2UIMessages)
            .map { KagentTurnFixtures.createSurface("s\($0)") }

        // When
        let batches = KagentTurnEventMapper.a2uiBatches(in: KagentTurnFixtures.artifact(
            [KagentTurnFixtures.a2uiPart(messages)], id: "artifact-1"
        ))

        // Then
        let batch = try XCTUnwrap(batches.first)
        XCTAssertEqual(batch.messages.count, KagentTurnEventMapper.maximumA2UIMessages)
        XCTAssertEqual(batch.surfaceIDs, (0..<KagentTurnEventMapper.maximumA2UIMessages).map { "s\($0)" })
    }

    func test_a2UIMessage_pastTheByteBound_isDropped_andItsNeighbourKept() throws {
        // Given: a message whose JSON is longer than the bound, beside a small one.
        let padding = String(repeating: "a", count: KagentTurnEventMapper.maximumA2UIMessageBytes)
        let oversized = "{\"version\": \"1.0\", \"text\": \"\(padding)\"}"

        // When
        let batches = KagentTurnEventMapper.a2uiBatches(in: KagentTurnFixtures.artifact(
            [KagentTurnFixtures.a2uiPart([oversized, KagentTurnFixtures.createSurface("s")])], id: "artifact-1"
        ))

        // Then
        let batch = try XCTUnwrap(batches.first)
        XCTAssertEqual(batch.messages, [KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("s"))])
    }

    func test_a2UIMessages_whoseKeysComeInAnotherOrder_areTheSameBytes() throws {
        // Given: one message, as protobuf reads it with each of two key orders.
        let create = KagentTurnFixtures.createSurface("s")
        func message(_ text: String) throws -> Data {
            let part = KagentTurnFixtures.dataPart(
                KagentTransportFixtures.array([try Google_Protobuf_Value(jsonString: text)]),
                mimeType: KagentTurnEventMapper.a2uiMIMEType
            )
            let batches = KagentTurnEventMapper.a2uiBatches(in: KagentTurnFixtures.artifact([part], id: "a"))
            return try XCTUnwrap(XCTUnwrap(batches.first).messages.first)
        }

        // When
        let first = try message("{\"b\": [1, {\"y\": 1, \"x\": 2}], \"a\": \"z\", \"c\": \(create)}")
        let second = try message("{\"c\": \(create), \"a\": \"z\", \"b\": [1, {\"x\": 2, \"y\": 1}]}")

        // Then
        XCTAssertEqual(first, second)

        // When: only a nested value differs.
        let other = try message("{\"c\": \(create), \"a\": \"y\", \"b\": [1, {\"x\": 2, \"y\": 1}]}")

        // Then
        XCTAssertNotEqual(first, other)
    }

    // MARK: - Private

    private static func text(of batch: KagentA2UIBatch) -> [String] {
        batch.messages.compactMap { String(bytes: $0, encoding: .utf8) }
    }

    // MARK: - Tests — stored tasks

    func test_storedArtifact_holdsItsA2UIBatchAmongItsEntries() {
        // Given
        let messages = Self.text(of: batch)

        // When
        let entries = KagentTurnEventMapper.entries(for: KagentTurnFixtures.task(
            state: .completed,
            artifacts: [KagentTurnFixtures.artifact([
                KagentTurnFixtures.textPart("Here."),
                KagentTurnFixtures.a2uiPart(messages)
            ], id: "artifact-1")]
        ))

        // Then
        XCTAssertEqual(entries, [
            .message(id: "artifact-1", role: .agent, text: "Here.", sentAt: nil, usage: nil),
            .a2ui(KagentA2UIBatch(id: "artifact-1/a2ui/1", messages: batch.messages, surfaceIDs: ["example_surface"]))
        ])
    }
}

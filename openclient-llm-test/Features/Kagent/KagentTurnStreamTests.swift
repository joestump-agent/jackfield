//
//  KagentTurnStreamTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import XCTest
@testable import openclient_llm

/// `KagentTurnEventMapper.Turn` over frames built with the generated types.
@MainActor
final class KagentTurnStreamTests: XCTestCase {
    // MARK: - Properties

    private let call = KagentTurnFixtures.toolPart(type: "function_call", name: "search", payload: "{}")
    private let result = KagentTurnFixtures.toolPart(type: "function_response", name: "search", payload: "4.0")

    // MARK: - Tests — snapshots

    func test_snapshot_repeatingStreamedToolParts_deliversThemOnce() {
        // Given: a call and its result arrive as artifacts.
        var turn = KagentTurnEventMapper.Turn()
        let streamed = turn.events(for: .message(KagentTurnFixtures.artifactUpdate([call], artifactID: "call")))
            + turn.events(for: .message(KagentTurnFixtures.artifactUpdate([result], artifactID: "result")))

        // When: the final task repeats both.
        let repeated = turn.events(for: .message(snapshot))

        // Then
        XCTAssertEqual(streamed.filter(Self.isTool).count, 2)
        XCTAssertEqual(repeated, [.finished(.completed)])
    }

    func test_snapshot_firstToCarryToolParts_deliversThem() {
        // Given
        var turn = KagentTurnEventMapper.Turn()

        // When
        let events = turn.events(for: .message(snapshot))

        // Then
        XCTAssertEqual(events.filter(Self.isTool).count, 2)
        XCTAssertTrue(events.contains(.finished(.completed)))
    }

    // MARK: - Private

    private var snapshot: Lf_A2a_V1_StreamResponse {
        KagentTurnFixtures.taskSnapshot(
            state: .completed,
            artifacts: [
                KagentTurnFixtures.artifact([call], id: "call"),
                KagentTurnFixtures.artifact([result], id: "result")
            ]
        )
    }

    private static func isTool(_ event: KagentTurnEvent) -> Bool {
        switch event {
        case .toolCall, .toolResult: true
        default: false
        }
    }
}

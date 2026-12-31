//
//  AgentToolGroupSummaryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentToolGroupSummaryTests: XCTestCase {
    func test_init_allShellCalls_countsCommands() {
        // Given
        let calls = [makeCall(id: "a", result: "x"), makeCall(id: "b", result: "y")]

        // When
        let summary = AgentToolGroupSummary(calls: calls)

        // Then
        XCTAssertEqual(summary.title, "2 commands")
        XCTAssertEqual(summary.symbolName, "terminal")
        XCTAssertEqual(summary.outcome, .completed)
    }

    func test_init_mixedCalls_countsToolCalls() {
        // Given
        let calls = [makeCall(id: "a", result: "x"), makeCall(id: "b", name: "get_weather", result: "y")]

        // When
        let summary = AgentToolGroupSummary(calls: calls)

        // Then
        XCTAssertEqual(summary.title, "2 tool calls")
        XCTAssertEqual(summary.symbolName, "wrench.and.screwdriver")
    }

    func test_outcome_runningWinsThenSharedOutcomeThenFailure() {
        // Given / When / Then
        XCTAssertEqual(AgentToolGroupSummary.outcome(of: [.failed, .running, .completed]), .running)
        XCTAssertEqual(AgentToolGroupSummary.outcome(of: [.denied, .denied]), .denied)
        XCTAssertEqual(AgentToolGroupSummary.outcome(of: [.completed, .failed]), .failed)
        XCTAssertEqual(AgentToolGroupSummary.outcome(of: [.completed, .skipped]), .completed)
    }

    func test_displayRows_sameToolRun_groupsCallsAndPreservesTheirState() {
        // Given
        let calls = [
            makeCall(id: "a", name: "search", result: "first"),
            makeCall(id: "b", name: "search", result: nil),
            makeCall(id: "c", name: "search", result: "Error executing search")
        ]

        // When
        let rows = AgentRoundCardState.displayRows(for: calls)

        // Then
        XCTAssertEqual(rows, [.group(id: "a", calls: calls)])
        guard let first = rows.first, case .group(_, let groupedCalls) = first else {
            return XCTFail("Expected one tool group")
        }
        XCTAssertEqual(groupedCalls.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(groupedCalls.map(\.outcome), [.completed, .running, .failed])
    }

    func test_displayRows_differentToolsBreakRunsAndPreserveCallOrder() {
        // Given
        let callA = makeCall(id: "a", name: "search")
        let callB = makeCall(id: "b", name: "search")
        let callC = makeCall(id: "c", name: "date")
        let callD = makeCall(id: "d", name: "date")
        let callE = makeCall(id: "e", name: "search")
        let callF = makeCall(id: "f", name: "date")

        // When
        let rows = AgentRoundCardState.displayRows(for: [callA, callB, callC, callD, callE, callF])

        // Then
        XCTAssertEqual(rows, [
            .group(id: "a", calls: [callA, callB]),
            .group(id: "c", calls: [callC, callD]),
            .call(callE),
            .call(callF)
        ])
    }

    func test_displayRows_callJoiningRun_keepsTheGroupID() {
        // Given
        let callA = makeCall(id: "a", name: "search")
        let callB = makeCall(id: "b", name: "search")
        let callC = makeCall(id: "c", name: "search")
        let before = AgentRoundCardState.displayRows(for: [callA, callB])

        // When
        let after = AgentRoundCardState.displayRows(for: [callA, callB, callC])

        // Then
        XCTAssertEqual(before.map(\.id), ["a"])
        XCTAssertEqual(after.map(\.id), before.map(\.id))
    }

    // MARK: - Private

    private func makeCall(
        id: String = "call",
        name: String = "Bash",
        arguments: String = #"{"command": "ls"}"#,
        result: String? = nil
    ) -> AgentToolCallState {
        AgentToolCallState(
            id: id,
            name: name,
            displayName: name,
            arguments: arguments,
            result: result,
            showsMonospacedName: true
        )
    }
}

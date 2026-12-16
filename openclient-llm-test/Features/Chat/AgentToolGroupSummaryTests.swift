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

//
//  AgentToolCallRowViewTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentToolCallRowViewTests: XCTestCase {
    func test_accessibilityName_shellCall_namesTheToolBeforeTheCommand() {
        // Given
        let call = makeCall(name: "bash", arguments: #"{"command":"ls -la"}"#)

        // When
        let sut = makeView(call)

        // Then
        XCTAssertEqual(call.title, "$ ls -la")
        XCTAssertEqual(sut.accessibilityName, "bash, \(call.title)")
    }

    func test_accessibilityName_todosCall_namesProgressOnce() {
        // Given
        let call = makeCall(
            name: "todos",
            displayName: "Track Tasks",
            arguments: #"{"todos":[{"content":"Draft","status":"completed"},{"content":"Write","status":"pending"}]}"#
        )

        // When
        let sut = makeView(call)

        // Then
        XCTAssertEqual(call.title, "Track Tasks · 1/2")
        XCTAssertEqual(sut.accessibilityName, call.title)
    }

    func test_accessibilityName_refusedTodosCall_isTheToolName() {
        // Given
        let call = makeCall(
            name: "todos",
            displayName: "Track Tasks",
            arguments: #"{"todos":[{"content":"A","status":"in_progress"},{"content":"B","status":"in_progress"}]}"#
        )

        // When
        let sut = makeView(call)

        // Then
        XCTAssertEqual(sut.accessibilityName, "Track Tasks")
    }

    func test_accessibilityName_genericCall_isTheDisplayName() {
        // Given
        let call = makeCall(name: "web_search", displayName: "Search the Web")

        // When
        let sut = makeView(call)

        // Then
        XCTAssertEqual(sut.accessibilityName, "Search the Web")
    }

    // MARK: - Private

    private func makeCall(name: String, displayName: String? = nil, arguments: String = "{}") -> AgentToolCallState {
        AgentToolCallState(
            id: "call",
            name: name,
            displayName: displayName ?? name,
            arguments: arguments,
            result: nil
        )
    }

    private func makeView(_ call: AgentToolCallState) -> AgentToolCallRowView {
        AgentToolCallRowView(call: call, roundIndex: 0, roundUsage: nil, showsDebugDetails: false)
    }
}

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

    func test_accessibilityName_fileCall_namesLocalizedOperationBeforePath() {
        // Given
        let call = makeCall(name: "read_file", arguments: #"{"path":"README.md"}"#)

        // When
        let sut = makeView(call)

        // Then
        XCTAssertEqual(sut.accessibilityName, "Read File, README.md")
    }

    func test_rowServerIconReference_fileCall_usesOperationSymbolAndGenericCallKeepsServerIcon() {
        // Given
        let reference = MCPServerIconReference(source: .selfhSt, name: "files")
        let fileCall = makeCall(
            name: "Read",
            arguments: #"{"path":"README.md"}"#,
            serverIconReference: reference
        )
        let genericCall = makeCall(
            name: "custom_tool",
            displayName: "Custom Tool",
            arguments: #"{"path":"README.md"}"#,
            serverIconReference: reference
        )

        // When / Then
        XCTAssertNil(makeView(fileCall).rowServerIconReference)
        XCTAssertEqual(makeView(genericCall).rowServerIconReference, reference)
    }

    // MARK: - Private

    private func makeCall(
        name: String,
        displayName: String? = nil,
        arguments: String = "{}",
        serverIconReference: MCPServerIconReference? = nil
    ) -> AgentToolCallState {
        AgentToolCallState(
            id: "call",
            name: name,
            displayName: displayName ?? name,
            arguments: arguments,
            result: nil,
            serverIconReference: serverIconReference
        )
    }

    private func makeView(_ call: AgentToolCallState) -> AgentToolCallRowView {
        AgentToolCallRowView(call: call, roundIndex: 0, roundUsage: nil, showsDebugDetails: false)
    }
}

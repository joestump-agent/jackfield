//
//  AgentToolCallStateShellTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How a call to a shell tool reads in the activity feed.
@MainActor
final class AgentToolCallStateShellTests: XCTestCase {
    // MARK: - Row

    func test_title_shellCallWithDescription_showsDescriptionWithTerminalSymbol() {
        // Given
        let call = makeCall(arguments: #"{"command": "git status", "description": "Show status"}"#)

        // When / Then
        XCTAssertEqual(call.title, "Show status")
        XCTAssertFalse(call.showsMonospacedTitle)
        XCTAssertEqual(call.symbolName, "terminal")
    }

    func test_title_shellCallWithoutDescription_showsCommandInMonospace() {
        // Given
        let call = makeCall(arguments: #"{"command": "ls -la"}"#)

        // When / Then
        XCTAssertEqual(call.title, "$ ls -la")
        XCTAssertTrue(call.showsMonospacedTitle)
    }

    func test_title_otherTool_keepsDisplayNameAndMonospace() {
        // Given
        let call = makeCall(name: "get_weather", arguments: #"{"command": "ls"}"#)

        // When / Then
        XCTAssertNil(call.shellCommand)
        XCTAssertEqual(call.title, "get_weather")
        XCTAssertTrue(call.showsMonospacedTitle)
        XCTAssertEqual(call.symbolName, "hammer")
        XCTAssertNil(call.displayCommand)
    }

    func test_displayCommand_controlAndBidirectionalCharacters_areEscaped() throws {
        // Given
        let call = makeCall(arguments: #"{"command": "echo ‮ok\u0007"}"#)

        // When / Then
        XCTAssertEqual(try XCTUnwrap(call.displayCommand), #"echo \u{202E}ok\u{0007}"#)
    }

    // MARK: - Output

    func test_displayOutput_resultHoldingJSON_isUnwrappedAndPrettyPrinted() throws {
        // Given
        let call = makeCall(result: #"{"result": "{\"total_count\":4,\"ok\":true}"}"#)

        // When / Then
        XCTAssertEqual(try XCTUnwrap(call.displayOutput), "{\n  \"total_count\" : 4,\n  \"ok\" : true\n}")
    }

    func test_displayOutput_untrustedEnvelope_dropsTerminalEscapesAndEscapesControls() throws {
        // Given
        let inner = #"{"stdout": "\u001b[32mok\u001b[0m\u0007"}"#
        let envelope = try JSONSerialization.data(withJSONObject: ["untrustedExternalToolResult": inner])
        let call = makeCall(result: try XCTUnwrap(String(bytes: envelope, encoding: .utf8)))

        // When / Then
        XCTAssertEqual(try XCTUnwrap(call.displayOutput), #"ok\u{0007}"#)
    }

    func test_displayOutput_runningOrOtherTool_isNil() {
        // Given / When / Then
        XCTAssertNil(makeCall(result: nil).displayOutput)
        XCTAssertNil(makeCall(name: "get_weather", result: "done").displayOutput)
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

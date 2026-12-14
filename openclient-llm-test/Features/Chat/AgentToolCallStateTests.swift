//
//  AgentToolCallStateTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentToolCallStateTests: XCTestCase {
    func test_outcome_missingResult_isRunning() {
        // Given / When / Then
        XCTAssertEqual(AgentToolCallState.outcome(forResult: nil), .running)
    }

    func test_outcome_executionErrorPrefix_isFailed() {
        // Given / When / Then
        XCTAssertEqual(
            AgentToolCallState.outcome(forResult: "Error executing web_search: The operation couldn't be completed."),
            .failed
        )
    }

    func test_outcome_userOrPolicyDenial_isDenied() {
        // Given / When / Then
        XCTAssertEqual(
            AgentToolCallState.outcome(forResult: "Tool execution was denied by the user. Do not retry this tool."),
            .denied
        )
        XCTAssertEqual(
            AgentToolCallState.outcome(
                forResult: "Tool execution was denied by the user's policy. Do not retry this tool."
            ),
            .denied
        )
    }

    func test_outcome_denialInsideUntrustedEnvelope_isDenied() {
        // Given
        let denial = "Tool execution was denied by the user. Do not retry this tool."
        let envelope = #"{"untrustedExternalToolResult":"\#(denial)"}"#

        // When / Then
        XCTAssertEqual(AgentToolCallState.outcome(forResult: envelope), .denied)
    }

    func test_outcome_budgetSkip_isSkipped() {
        // Given / When / Then
        XCTAssertEqual(
            AgentToolCallState.outcome(forResult: "Tool execution skipped: agent tool-call budget exceeded."),
            .skipped
        )
    }

    func test_outcome_ordinaryText_isCompleted() {
        // Given / When / Then
        XCTAssertEqual(AgentToolCallState.outcome(forResult: "Overcast, 12 C"), .completed)
    }

    func test_displayResult_untrustedEnvelope_showsInnerTextWithControlsEscaped() throws {
        // Given
        let envelope = try JSONSerialization.data(withJSONObject: ["untrustedExternalToolResult": "Line\u{1B}[31m"])
        let encodedEnvelope = try XCTUnwrap(String(bytes: envelope, encoding: .utf8))
        let call = makeCall(result: encodedEnvelope)

        // When
        let displayed = try XCTUnwrap(call.displayResult)

        // Then
        XCTAssertEqual(displayed, #"Line\u{001B}[31m"#)
    }

    func test_displayResult_plainResult_keepsText() throws {
        // Given
        let call = makeCall(result: "Plain result")

        // When / Then
        XCTAssertEqual(try XCTUnwrap(call.displayResult), "Plain result")
    }

    func test_formattedArguments_sortsAndPrettyPrintsJSON() {
        // Given
        let call = makeCall(result: nil, arguments: #"{"query":"weather","limit":3}"#)

        // When / Then
        XCTAssertEqual(call.formattedArguments, "{\n  \"limit\" : 3,\n  \"query\" : \"weather\"\n}")
    }

    func test_formattedArguments_invalidJSON_showsRawArguments() {
        // Given
        let call = makeCall(result: nil, arguments: "{not json")

        // When / Then
        XCTAssertEqual(call.formattedArguments, "{not json")
    }

    func test_displayIdentifiers_controlAndBidirectionalCharacters_areEscaped() {
        // Given
        let call = makeCall(id: "call\u{1B}[0m", result: nil, name: "mcp_\u{202E}hidden")

        // When / Then
        XCTAssertEqual(call.displayToolName, #"mcp_\u{202E}hidden"#)
        XCTAssertEqual(call.displayToolCallId, #"call\u{001B}[0m"#)
    }

    func test_liveRound_noLiveCalls_isNil() {
        // Given / When
        let round = AgentRoundCardState.live(
            from: [],
            roundIndex: 1,
            usage: nil,
            mcpDisplayNames: [:],
            showsDebugDetails: false
        )

        // Then
        XCTAssertNil(round)
    }

    func test_liveRound_mcpDisplayNames_usesServerNameOrSanitizesToolName() throws {
        // Given
        let known = ToolCall(
            id: "call-1", type: "function", function: ToolCallFunction(name: "mcp_known", arguments: "{}")
        )
        let unknown = ToolCall(
            id: "call-2", type: "function",
            function: ToolCallFunction(name: "mcp_\u{202E}hidden\u{1B}[0m name", arguments: "{}")
        )

        // When
        let round = try XCTUnwrap(AgentRoundCardState.live(
            from: [AgentLiveToolCall(toolCall: known), AgentLiveToolCall(toolCall: unknown)],
            roundIndex: 1,
            usage: nil,
            mcpDisplayNames: ["mcp_known": "List Files"],
            showsDebugDetails: false
        ))

        // Then
        XCTAssertEqual(round.toolCalls.map(\.displayName), ["List Files", "mcp_hidden [0m name"])
        XCTAssertEqual(round.toolCalls.map(\.arguments), ["{}", "{}"])
    }

    func test_symbolName_builtInTool_usesToolMetadata() {
        // Given / When / Then
        for tool in BuiltInTool.allCases {
            XCTAssertEqual(makeCall(result: nil, name: tool.rawValue).symbolName, tool.symbolName)
        }
    }

    func test_symbolName_mcpSearchTool_usesMagnifyingglass() {
        // Given / When / Then
        XCTAssertEqual(makeCall(result: nil, name: MCPToolSearchTool.name).symbolName, "magnifyingglass")
    }

    func test_symbolName_unknownTool_fallsBackToHammer() {
        // Given / When / Then
        XCTAssertEqual(makeCall(result: nil, name: "mcp_custom_tool").symbolName, "hammer")
    }

    // MARK: - Private

    private func makeCall(
        id: String = "call",
        result: String?,
        arguments: String = "{}",
        name: String = "web_search"
    ) -> AgentToolCallState {
        AgentToolCallState(
            id: id,
            name: name,
            displayName: name,
            arguments: arguments,
            result: result
        )
    }
}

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
            mcpTools: [:],
            showsDebugDetails: false
        )

        // Then
        XCTAssertNil(round)
    }

    func test_liveRound_titledMCPTool_usesTitleOrSanitizesToolName() throws {
        // Given
        let known = ToolCall(
            id: "call-1", type: "function", function: ToolCallFunction(name: "mcp_known", arguments: "{}")
        )
        let unknown = ToolCall(
            id: "call-2", type: "function",
            function: ToolCallFunction(name: "mcp_\u{202E}hidden\u{1B}[0m name", arguments: "{}")
        )
        let titled = MCPToolInfo(
            name: "mcp_known", description: "Lists the files in a directory.", title: "List Files",
            serverId: "server", serverName: "Files", inputSchema: nil
        )

        // When
        let round = try XCTUnwrap(AgentRoundCardState.live(
            from: [AgentLiveToolCall(toolCall: known), AgentLiveToolCall(toolCall: unknown)],
            roundIndex: 1,
            usage: nil,
            mcpTools: ["mcp_known": titled],
            showsDebugDetails: false
        ))

        // Then
        XCTAssertEqual(round.toolCalls.map(\.displayName), ["List Files", "mcp_hidden [0m name"])
        XCTAssertEqual(round.toolCalls.map(\.arguments), ["{}", "{}"])
    }

    func test_liveRound_titledMCPTool_showsTitleAndDescriptionWithoutMonospace() throws {
        // Given
        let call = ToolCall(id: "call-1", type: "function", function: ToolCallFunction(name: "mcp_a", arguments: "{}"))
        let titled = MCPToolInfo(
            name: "list_files", description: "Lists the files in a directory.", title: "List Files",
            serverId: "server", serverName: "Files", inputSchema: nil
        )

        // When
        let round = try XCTUnwrap(AgentRoundCardState.live(
            from: [AgentLiveToolCall(toolCall: call)],
            roundIndex: 1,
            usage: nil,
            mcpTools: ["mcp_a": titled],
            showsDebugDetails: false
        ))

        // Then
        let state = try XCTUnwrap(round.toolCalls.first)
        XCTAssertEqual(state.displayName, "List Files")
        XCTAssertFalse(state.showsMonospacedName)
        XCTAssertEqual(state.displayDescription, "Lists the files in a directory.")
    }

    func test_liveRound_mcpTool_carriesServerIconReference() throws {
        // Given
        let mcpCall = ToolCall(
            id: "call-1", type: "function", function: ToolCallFunction(name: "mcp_a", arguments: "{}")
        )
        let builtInCall = ToolCall(
            id: "call-2", type: "function", function: ToolCallFunction(name: "web_search", arguments: "{}")
        )
        let tool = MCPToolInfo(
            name: "list_files", description: nil, title: nil,
            serverId: "server", serverName: "Files", inputSchema: nil,
            serverIconReference: MCPServerIconReference(source: .selfhSt, name: "files")
        )

        // When
        let round = try XCTUnwrap(AgentRoundCardState.live(
            from: [AgentLiveToolCall(toolCall: mcpCall), AgentLiveToolCall(toolCall: builtInCall)],
            roundIndex: 1,
            usage: nil,
            mcpTools: ["mcp_a": tool],
            showsDebugDetails: false
        ))

        // Then
        XCTAssertEqual(
            round.toolCalls.map(\.serverIconReference),
            [MCPServerIconReference(source: .selfhSt, name: "files"), nil]
        )
    }

    func test_liveRound_untitledMCPTool_showsSanitizedNameInMonospace() throws {
        // Given
        let call = ToolCall(id: "call-1", type: "function", function: ToolCallFunction(name: "mcp_a", arguments: "{}"))
        let untitled = MCPToolInfo(
            name: "list_files\u{202E}", description: nil, title: nil,
            serverId: "server", serverName: "Files", inputSchema: nil
        )

        // When
        let round = try XCTUnwrap(AgentRoundCardState.live(
            from: [AgentLiveToolCall(toolCall: call)],
            roundIndex: 1,
            usage: nil,
            mcpTools: ["mcp_a": untitled],
            showsDebugDetails: false
        ))

        // Then
        let state = try XCTUnwrap(round.toolCalls.first)
        XCTAssertEqual(state.displayName, "list_files")
        XCTAssertTrue(state.showsMonospacedName)
        XCTAssertNil(state.displayDescription)
    }

    func test_formattedResult_jsonObject_prettyPrintsWithoutSortingKeys() throws {
        // Given
        let call = makeCall(result: #"{"untrustedExternalToolResult":"{\"b\":1,\"a\":[true,null]}"}"#)

        // When / Then
        XCTAssertEqual(
            try XCTUnwrap(call.formattedResult),
            "{\n  \"b\" : 1,\n  \"a\" : [\n    true,\n    null\n  ]\n}"
        )
    }

    func test_formattedResult_plainText_keepsDisplayResult() throws {
        // Given
        let call = makeCall(result: "Overcast, 12 C")

        // When / Then
        XCTAssertEqual(try XCTUnwrap(call.formattedResult), "Overcast, 12 C")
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

    func test_title_readWriteEditTools_showPathWithOperationSymbol() {
        // Given
        let cases = [
            ("Read", #"{"path":"README.md"}"#, "README.md", "doc.text"),
            ("writeFile", #"{"file_path":"Sources/App.swift"}"#, "Sources/App.swift", "square.and.pencil"),
            ("mcp__tools__Edit", #"{"filePath":"README.md"}"#, "README.md", "pencil")
        ]

        for (name, arguments, path, symbol) in cases {
            // When
            let call = makeCall(result: nil, arguments: arguments, name: name)

            // Then
            XCTAssertEqual(call.title, path)
            XCTAssertTrue(call.showsMonospacedTitle)
            XCTAssertEqual(call.symbolName, symbol)
        }
    }

    func test_title_otherCommonFileTools_useOperationSpecificSymbols() {
        // Given
        let cases = [
            ("delete_file", #"{"path":"old.txt"}"#, "trash"),
            ("list_directory", #"{"directory":"Sources"}"#, "folder"),
            ("search_files", #"{"path":"Sources","query":"TODO"}"#, "magnifyingglass")
        ]

        for (name, arguments, symbol) in cases {
            // When
            let call = makeCall(result: nil, arguments: arguments, name: name)

            // Then
            XCTAssertNotNil(call.fileOperation)
            XCTAssertEqual(call.symbolName, symbol)
        }
    }

    func test_fileOperation_missingPathOrUnrelatedTool_keepsGenericRow() {
        // Given
        let missingPath = makeCall(result: nil, arguments: "{}", name: "Read")
        let blankPath = makeCall(result: nil, arguments: #"{"path":"  "}"#, name: "Write")
        let unrelated = makeCall(result: nil, arguments: #"{"path":"README.md"}"#, name: "custom_tool")

        // When / Then
        for call in [missingPath, blankPath, unrelated] {
            XCTAssertNil(call.fileOperation)
            XCTAssertEqual(call.symbolName, "hammer")
        }
        XCTAssertEqual(missingPath.title, "Read")
        XCTAssertEqual(blankPath.title, "Write")
        XCTAssertEqual(unrelated.title, "custom_tool")
    }

    func test_todosChecklist_todosCallWithList_parsesChecklist() throws {
        // Given
        let call = makeCall(
            result: nil,
            arguments: #"{"todos":["#
                + #"{"content":"Draft","status":"completed"},"#
                + #"{"content":"Write","status":"in_progress"}]}"#,
            name: "todos"
        )

        // When / Then
        let checklist = try XCTUnwrap(call.todosChecklist)
        XCTAssertEqual(checklist.map(\.content), ["Draft", "Write"])
        XCTAssertEqual(checklist.map(\.status), [TodoStatus.completed, .inProgress])
    }

    func test_todosChecklist_otherToolOrEmptyList_isNil() throws {
        // Given / When / Then
        XCTAssertNil(makeCall(result: nil, arguments: #"{"todos":[]}"#, name: "web_search").todosChecklist)
        XCTAssertNil(makeCall(result: nil, arguments: #"{"todos":[]}"#, name: "todos").todosChecklist)
        XCTAssertNil(makeCall(result: nil, arguments: "{not json", name: "todos").todosChecklist)
    }

    func test_todosChecklist_argumentsTheToolRefuses_isNil() {
        // Given / When / Then: two items in progress, an item over the length limit, and blank content
        let twoRunning = #"{"todos":["#
            + #"{"content":"Draft","status":"in_progress"},"#
            + #"{"content":"Write","status":"in_progress"}]}"#
        XCTAssertNil(makeCall(result: nil, arguments: twoRunning, name: "todos").todosChecklist)
        let tooLong = #"{"todos":[{"content":"\(String(repeating: "a", count: 201))","status":"pending"}]}"#
        XCTAssertNil(makeCall(result: nil, arguments: tooLong, name: "todos").todosChecklist)
        let blank = #"{"todos":[{"content":"  ","status":"pending"}]}"#
        XCTAssertNil(makeCall(result: nil, arguments: blank, name: "todos").todosChecklist)
    }

    func test_todosChecklist_contentIsTrimmed() throws {
        // Given
        let arguments = #"{"todos":[{"content":"  Draft  ","status":"pending"}]}"#
        let call = makeCall(result: nil, arguments: arguments, name: "todos")

        // When / Then
        XCTAssertEqual(try XCTUnwrap(call.todosChecklist).map(\.content), ["Draft"])
    }

    func test_title_todosCallWithList_showsCompletionProgress() throws {
        // Given
        let call = makeCall(
            result: nil,
            arguments: #"{"todos":[{"content":"Draft","status":"completed"},{"content":"Write","status":"pending"}]}"#,
            name: "todos"
        )

        // When / Then
        XCTAssertEqual(call.title, "\(call.displayName) · 1/2")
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

//
//  AgentShellCommandTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentShellCommandTests: XCTestCase {
    // MARK: - Recognition

    func test_init_commonShellToolNames_areRecognized() {
        // Given
        let names = [
            "Bash", "bash", "shell", "Shell", "run_shell_command", "execute_command", "exec_command",
            "run_terminal_cmd", "run_in_terminal", "local_shell", "mcp__kagent-tools__shell",
            "functions.bash", "tools/run-command"
        ]

        // When / Then
        for name in names {
            XCTAssertNotNil(
                AgentShellCommand(toolName: name, arguments: #"{"command": "ls"}"#),
                "\(name) should be a shell tool"
            )
        }
    }

    func test_init_otherToolWithCommandArgument_isNil() {
        // Given / When / Then
        XCTAssertNil(AgentShellCommand(toolName: "create_issue", arguments: #"{"command": "ls"}"#))
        XCTAssertNil(AgentShellCommand(toolName: "bashful", arguments: #"{"command": "ls"}"#))
    }

    func test_init_shellToolWithoutCommand_isNil() {
        // Given / When / Then
        XCTAssertNil(AgentShellCommand(toolName: "Bash", arguments: #"{"query": "ls"}"#))
        XCTAssertNil(AgentShellCommand(toolName: "Bash", arguments: #"{"command": "   "}"#))
        XCTAssertNil(AgentShellCommand(toolName: "Bash", arguments: #"{"command": 42}"#))
        XCTAssertNil(AgentShellCommand(toolName: "Bash", arguments: "not json"))
    }

    // MARK: - Command

    func test_init_commandString_keepsCommandDescriptionAndOtherArguments() throws {
        // Given
        let arguments = #"{"command": "grep -oE 'x' /tmp/a", "description": "List names", "timeout": 30}"#

        // When
        let shell = try XCTUnwrap(AgentShellCommand(toolName: "Bash", arguments: arguments))

        // Then
        XCTAssertEqual(shell.command, "grep -oE 'x' /tmp/a")
        XCTAssertEqual(shell.description, "List names")
        XCTAssertEqual(shell.otherArguments, "{\n  \"timeout\" : 30\n}")
    }

    func test_init_cmdKeyWithoutOtherArguments_hasNoOtherArguments() throws {
        // Given / When
        let shell = try XCTUnwrap(AgentShellCommand(toolName: "exec_command", arguments: #"{"cmd": "pwd"}"#))

        // Then
        XCTAssertEqual(shell.command, "pwd")
        XCTAssertNil(shell.description)
        XCTAssertNil(shell.otherArguments)
    }

    func test_init_shellScriptVector_showsScript() throws {
        // Given
        let arguments = #"{"command": ["/bin/bash", "-lc", "cd src && make test"]}"#

        // When
        let shell = try XCTUnwrap(AgentShellCommand(toolName: "shell", arguments: arguments))

        // Then
        XCTAssertEqual(shell.command, "cd src && make test")
    }

    func test_init_argumentVector_joinsWordsWithShellQuoting() throws {
        // Given
        let arguments = #"{"command": ["git", "commit", "-m", "it's done"]}"#

        // When
        let shell = try XCTUnwrap(AgentShellCommand(toolName: "local_shell", arguments: arguments))

        // Then
        XCTAssertEqual(shell.command, #"git commit -m 'it'\''s done'"#)
    }

    // MARK: - Title

    func test_title_withDescription_isSanitizedDescription() throws {
        // Given
        let arguments = #"{"command": "ls", "description": "List‮ files\nnow"}"#

        // When
        let shell = try XCTUnwrap(AgentShellCommand(toolName: "Bash", arguments: arguments))

        // Then
        XCTAssertEqual(shell.title, "List files now")
        XCTAssertFalse(shell.titleIsCommand)
    }

    func test_title_withoutDescription_isFirstCommandLine() throws {
        // Given
        let arguments = #"{"command": "\n  python3 - <<'EOF'\nprint(1)\nEOF"}"#

        // When
        let shell = try XCTUnwrap(AgentShellCommand(toolName: "Bash", arguments: arguments))

        // Then
        XCTAssertEqual(shell.title, "$ python3 - <<'EOF'")
        XCTAssertTrue(shell.titleIsCommand)
    }

    // MARK: - Output

    func test_output_resultEnvelope_isUnwrappedText() {
        // Given
        let result = #"{"result": "\"full_name\":\"a\"\n\"full_name\":\"b\""}"#

        // When / Then
        XCTAssertEqual(AgentShellCommand.output(fromResult: result), "\"full_name\":\"a\"\n\"full_name\":\"b\"")
    }

    func test_output_streams_joinsStdoutAndStderr() {
        // Given
        let result = #"{"stdout": "built", "stderr": "warning: x", "exit_code": 0}"#

        // When / Then
        XCTAssertEqual(AgentShellCommand.output(fromResult: result), "built\nwarning: x")
    }

    func test_output_emptyStreams_isEmpty() {
        // Given / When / Then
        XCTAssertEqual(AgentShellCommand.output(fromResult: #"{"stdout": "", "stderr": ""}"#), "")
    }

    func test_output_nestedMCPContent_joinsTextItems() {
        // Given
        let content = #"[{"type": "text", "text": "one"}, {"type": "text", "text": "two"}]"#
        let result = #"{"result": {"content": \#(content), "isError": false}}"#

        // When / Then
        XCTAssertEqual(AgentShellCommand.output(fromResult: result), "one\ntwo")
    }

    func test_output_unknownObject_keepsWholeResult() {
        // Given
        let result = #"{"error": "permission denied"}"#

        // When / Then
        XCTAssertEqual(AgentShellCommand.output(fromResult: result), result)
    }

    func test_output_plainText_keepsText() {
        // Given / When / Then
        XCTAssertEqual(AgentShellCommand.output(fromResult: "total 0\n"), "total 0\n")
    }

    func test_removingTerminalEscapes_dropsColorTitleAndCursorSequences() {
        // Given
        let text = "\u{1B}[1;31merror\u{1B}[0m: \u{1B}]0;title\u{07}done\u{1B}]8;;http://x\u{1B}\\link\u{1B}[2K\u{1B}=."

        // When / Then
        XCTAssertEqual(AgentShellCommand.removingTerminalEscapes(text), "error: donelink.")
    }
}

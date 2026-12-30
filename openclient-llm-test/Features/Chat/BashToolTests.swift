//
//  BashToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Synchronization
import XCTest
@testable import openclient_llm

@MainActor
final class BashToolTests: XCTestCase {
    private var root: URL!
    private var outside: URL!
    private var runner: MockShellCommandRunner!
    private var sut: BashTool!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = fileManager.temporaryDirectory.appending(path: "BashToolTests-" + UUID().uuidString)
        root = base.appending(path: "root", directoryHint: .isDirectory)
        outside = base.appending(path: "outside", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        runner = MockShellCommandRunner()
        sut = BashTool(workspace: DesktopWorkspace(root: try XCTUnwrap(root)), runner: runner)
    }

    override func tearDownWithError() throws {
        if let root {
            try? fileManager.removeItem(at: root.deletingLastPathComponent())
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    /// Asserts the call throws `expected` without reaching the runner.
    private func assertThrows<E: Error & Equatable>(
        _ expected: E, from arguments: String, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await sut.execute(arguments: arguments)
            XCTFail("Expected an error", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? E, expected, file: file, line: line)
        }
        XCTAssertEqual(runner.commands.count, 0, file: file, line: line)
    }

    // MARK: - Definition

    func test_definition_nameAndParameters_isBashWithRequiredCommand() throws {
        // Given
        let tool = try XCTUnwrap(sut)

        // When
        let function = tool.definition.function

        // Then
        XCTAssertEqual(function.name, "bash")
        XCTAssertEqual(Set(function.parameters.properties.keys), ["command", "cwd", "timeout", "description"])
        XCTAssertEqual(function.parameters.required, ["command"])
        guard case .allowed(false)? = function.parameters.additionalProperties else {
            return XCTFail("Expected additionalProperties to be false")
        }
    }

    // MARK: - Arguments

    func test_execute_missingCommand_throwsBeforeRunning() async throws {
        // Given
        let tool = try XCTUnwrap(sut)

        // When / Then
        await assertThrows(BashTool.ExecutionError.missingCommand, from: #"{"timeout":10}"#)
    }

    func test_execute_blankCommand_throwsBeforeRunning() async throws {
        // Given
        sut = try XCTUnwrap(sut)

        // When / Then
        await assertThrows(BashTool.ExecutionError.emptyCommand, from: #"{"command":"   \n"}"#)
    }

    func test_execute_commandOverLimit_throwsBeforeRunning() async throws {
        // Given
        let command = String(repeating: "a", count: BashTool.maximumCommandLength + 1)

        // When / Then
        await assertThrows(BashTool.ExecutionError.commandTooLong, from: #"{"command":"\#(command)"}"#)
    }

    func test_execute_timeoutOutOfRange_throwsBeforeRunning() async throws {
        // Given
        sut = try XCTUnwrap(sut)

        // When / Then
        await assertThrows(BashTool.ExecutionError.invalidTimeout, from: #"{"command":"ls","timeout":0}"#)
        await assertThrows(BashTool.ExecutionError.invalidTimeout, from: #"{"command":"ls","timeout":601}"#)
    }

    func test_execute_unknownKey_throwsBeforeRunning() async throws {
        // Given
        sut = try XCTUnwrap(sut)

        // When / Then
        await assertThrows(BashTool.ExecutionError.unknownParameter("shell"), from: #"{"command":"ls","shell":"sh"}"#)
    }

    func test_execute_wrongType_throwsBeforeRunning() async throws {
        // Given
        sut = try XCTUnwrap(sut)

        // When / Then
        await assertThrows(BashTool.ExecutionError.invalidType(parameter: "command"), from: #"{"command":42}"#)
    }

    func test_execute_nonObjectJSON_throwsBeforeRunning() async throws {
        // Given
        sut = try XCTUnwrap(sut)

        // When / Then
        await assertThrows(BashTool.ExecutionError.notAnObject, from: #""ls""#)
    }

    func test_execute_oversizedArguments_throwsBeforeRunning() async throws {
        // Given
        let padding = String(repeating: "b", count: BashTool.maximumArgumentsBytes + 1)

        // When / Then
        await assertThrows(BashTool.ExecutionError.argumentsTooLarge, from: #"{"description":"\#(padding)"}"#)
    }

    func test_execute_descriptionOverLimit_throwsBeforeRunning() async throws {
        // Given
        let description = String(repeating: "c", count: BashTool.maximumDescriptionLength + 1)

        let arguments = #"{"command":"ls","description":"\#(description)"}"#

        // When / Then
        await assertThrows(BashTool.ExecutionError.descriptionTooLong, from: arguments)
    }

    func test_execute_cwdOutsideWorkspace_throwsBeforeRunning() async throws {
        // Given
        let outsidePath = try XCTUnwrap(outside).path

        // When / Then
        await assertThrows(
            DesktopWorkspaceError.outsideWorkspace,
            from: #"{"command":"ls","cwd":"\#(outsidePath)"}"#
        )
    }

    // MARK: - Execution

    func test_execute_validArguments_runsLoginShellInWorkspaceRootWithDefaults() async throws {
        // Given
        let tool = try XCTUnwrap(sut)
        runner.result = ShellCommandResult(exitCode: 0, output: "built\n")

        // When
        _ = try await tool.execute(arguments: #"{"command":"make build","description":"Builds the project"}"#)

        // Then
        let command = try XCTUnwrap(runner.commands.first)
        XCTAssertEqual(command.executable, "/bin/zsh")
        XCTAssertEqual(command.arguments, ["-lc", "make build"])
        XCTAssertEqual(command.currentDirectoryURL, tool.workspace.root)
        XCTAssertEqual(command.timeout, .seconds(BashTool.defaultTimeoutSeconds))
        XCTAssertEqual(command.outputLimitBytes, BashTool.outputLimitBytes)
    }

    func test_execute_cwdInsideWorkspace_runsThereWithRequestedTimeout() async throws {
        // Given
        let tool = try XCTUnwrap(sut)

        // When
        _ = try await tool.execute(arguments: #"{"command":"ls","cwd":"Sources","timeout":300}"#)

        // Then
        let command = try XCTUnwrap(runner.commands.first)
        XCTAssertEqual(command.currentDirectoryURL, tool.workspace.root.appending(path: "Sources"))
        XCTAssertEqual(command.timeout, .seconds(300))
    }

    func test_execute_exitCode_reportsExitCodeAndOutput() async throws {
        // Given
        runner.result = ShellCommandResult(exitCode: 3, output: "  hello world  \n")

        // When
        let result = try await XCTUnwrap(sut).execute(arguments: #"{"command":"false"}"#)

        // Then
        XCTAssertEqual(result.text, "Exit code: 3\nhello world")
    }

    func test_execute_signal_reportsTerminatedBySignal() async throws {
        // Given
        runner.result = ShellCommandResult(terminationSignal: 9, output: "")

        // When
        let result = try await XCTUnwrap(sut).execute(arguments: #"{"command":"sleep 9"}"#)

        // Then
        XCTAssertEqual(result.text, "Terminated by signal 9")
    }

    func test_execute_timedOut_reportsTimeoutAndOutput() async throws {
        // Given
        runner.result = ShellCommandResult(terminationSignal: 15, output: "compiling...", didTimeOut: true)

        // When
        let result = try await XCTUnwrap(sut).execute(arguments: #"{"command":"make","timeout":45}"#)

        // Then
        XCTAssertEqual(result.text, "Command timed out after 45 seconds.\ncompiling...")
    }

    func test_execute_nonZeroExit_returnsResultInsteadOfThrowing() async throws {
        // Given
        runner.result = ShellCommandResult(exitCode: 1, output: "error: no rule to make target")

        // When
        let result = try await XCTUnwrap(sut).execute(arguments: #"{"command":"make nope"}"#)

        // Then
        XCTAssertTrue(result.text.hasPrefix("Exit code: 1"))
        XCTAssertEqual(runner.commands.count, 1)
    }

    func test_execute_truncatedOutput_namesDroppedBytes() async throws {
        // Given
        runner.result = ShellCommandResult(exitCode: 0, output: "x", truncatedOutputBytes: 12)

        // When
        let result = try await XCTUnwrap(sut).execute(arguments: #"{"command":"yes"}"#)

        // Then
        XCTAssertEqual(result.text, "Exit code: 0\nx\n[... 12 more bytes of output were not captured ...]")
    }

    func test_resultText_outputOverLimit_truncatedWithinLimit() throws {
        // Given
        let limit = DesktopCodingTools.resultCharacterLimit
        let output = String(repeating: "a", count: limit) + "MIDDLE" + String(repeating: "z", count: limit)
        runner.result = ShellCommandResult(exitCode: 0, output: output)

        // When
        let text = BashTool.resultText(for: runner.result, timeoutSeconds: 120)

        // Then
        XCTAssertLessThanOrEqual(text.count, limit)
        XCTAssertTrue(text.hasPrefix("Exit code: 0\n" + String(repeating: "a", count: 100)))
        XCTAssertTrue(text.hasSuffix(String(repeating: "z", count: 100)))
        XCTAssertFalse(text.contains("MIDDLE"))
        XCTAssertEqual(
            text.split(separator: "\n").filter { $0.contains("characters truncated") }.count,
            1
        )
        XCTAssertTrue(text.hasSuffix(String(repeating: "z", count: limit / 10)), "The tail keeps the last 10%")
        XCTAssertFalse(text.hasSuffix(String(repeating: "z", count: limit / 5)), "The tail is not 20% of the limit")
    }

    // MARK: - Built-in registration

    func test_builtInTool_bash_defaultsToAskAndGuidesTheModel() throws {
        // Given
        let tool = try XCTUnwrap(BuiltInTool(rawValue: "bash"))

        // When / Then
        XCTAssertEqual(tool, .bash)
        XCTAssertEqual(tool.defaultPermission, .ask)
        XCTAssertTrue(tool.isDesktopCodingTool)
        XCTAssertTrue(tool.agentGuidance.hasPrefix("- `bash`:"))
        XCTAssertTrue(tool.agentGuidance.hasSuffix("\n"))
    }
}

// MARK: - Mock

private final class MockShellCommandRunner: ShellCommandRunning {
    private struct State {
        var commands: [ShellCommand] = []
        var result = ShellCommandResult(exitCode: 0, output: "")
    }

    private let state = Mutex(State())

    var commands: [ShellCommand] {
        state.withLock(\.commands)
    }

    var result: ShellCommandResult {
        get { state.withLock(\.result) }
        set { state.withLock { $0.result = newValue } }
    }

    func run(_ command: ShellCommand) async throws -> ShellCommandResult {
        state.withLock { $0.commands.append(command) }
        return result
    }
}

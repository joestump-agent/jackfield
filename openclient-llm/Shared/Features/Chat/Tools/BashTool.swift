//
//  BashTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The `bash` coding tool. It runs one command in the user's login shell inside the coding
/// folder, with the user's own access, and returns the exit status and the combined output.
struct BashTool: ChatToolProtocol {
    nonisolated static let shellPath = "/bin/zsh"
    nonisolated static let defaultTimeoutSeconds = 120
    nonisolated static let timeoutRange = 1...600
    nonisolated static let maximumCommandLength = 20_000
    nonisolated static let maximumDescriptionLength = 1_024
    nonisolated static let maximumArgumentsBytes = 65_536
    nonisolated static let outputLimitBytes = 1_048_576

    nonisolated static let parameterNames: Set<String> = ["command", "cwd", "timeout", "description"]

    let workspace: DesktopWorkspace
    let runner: any ShellCommandRunning

    init(
        workspace: DesktopWorkspace,
        runner: any ShellCommandRunning = DesktopShellCommandRunner.default
    ) {
        self.workspace = workspace
        self.runner = runner
    }

    // MARK: - Definition

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: BuiltInTool.bash.rawValue,
                description: "Run a command in the user's login shell (zsh) on this Mac, inside the " +
                    "coding folder. " +
                    "Returns the exit code or terminating signal and the combined stdout and stderr, bounded in " +
                    "size. " +
                    "It is not confined to the coding folder: the command runs with the user's own access.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "command": ToolParameterProperty(
                            type: "string",
                            description: "The command to run in the user's login shell"
                        ),
                        "cwd": ToolParameterProperty(
                            type: "string",
                            description: "Working directory, relative to the coding folder unless absolute inside " +
                                "it. " +
                                "Defaults to the coding folder"
                        ),
                        "timeout": ToolParameterProperty(
                            type: "integer",
                            description: "Seconds to let the command run, 1 to 600. Defaults to 120"
                        ),
                        "description": ToolParameterProperty(
                            type: "string",
                            description: "Clear, active-voice description of what this command does, shown to the user"
                        )
                    ],
                    required: ["command"],
                    additionalProperties: .allowed(false)
                )
            )
        )
    }

    // MARK: - ChatToolProtocol

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let input = try Self.parse(arguments)
        let directory = try workspace.resolve(input.cwd ?? "")
        let result = try await runner.run(
            ShellCommand(
                executable: Self.shellPath,
                arguments: ["-lc", input.command],
                currentDirectoryURL: directory,
                timeout: .seconds(input.timeoutSeconds),
                outputLimitBytes: Self.outputLimitBytes
            )
        )
        return ToolExecutionResult(text: Self.resultText(for: result, timeoutSeconds: input.timeoutSeconds))
    }

    // MARK: - Arguments

    struct Input: Equatable {
        let command: String
        let cwd: String?
        let timeoutSeconds: Int
    }

    /// Validates every argument before anything runs, so an invalid call never starts a process.
    static func parse(_ arguments: String) throws -> Input {
        guard arguments.utf8.count <= maximumArgumentsBytes else { throw ExecutionError.argumentsTooLarge }
        let data = Data(arguments.utf8)
        guard let object = try? JSONDecoder().decode([String: BashArgumentValue].self, from: data) else {
            throw ExecutionError.notAnObject
        }
        if let unknown = object.keys.first(where: { !parameterNames.contains($0) }) {
            throw ExecutionError.unknownParameter(unknown)
        }
        let command = try string(object["command"], parameter: "command")
        guard let command else { throw ExecutionError.missingCommand }
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExecutionError.emptyCommand
        }
        guard command.utf8.count <= maximumCommandLength else { throw ExecutionError.commandTooLong }
        let cwd = try string(object["cwd"], parameter: "cwd")
        let timeoutSeconds = try integer(object["timeout"], parameter: "timeout")
            ?? defaultTimeoutSeconds
        guard timeoutRange.contains(timeoutSeconds) else { throw ExecutionError.invalidTimeout }
        let description = try string(object["description"], parameter: "description")
        let descriptionLength = description?.utf8.count ?? 0
        guard descriptionLength <= maximumDescriptionLength else { throw ExecutionError.descriptionTooLong }
        return Input(command: command, cwd: cwd, timeoutSeconds: timeoutSeconds)
    }

    private static func string(_ value: BashArgumentValue?, parameter: String) throws -> String? {
        guard let value else { return nil }
        guard case .string(let text) = value else { throw ExecutionError.invalidType(parameter: parameter) }
        return text
    }

    private static func integer(_ value: BashArgumentValue?, parameter: String) throws -> Int? {
        guard let value else { return nil }
        guard case .integer(let number) = value else { throw ExecutionError.invalidType(parameter: parameter) }
        return number
    }

    nonisolated enum ExecutionError: LocalizedError, Equatable {
        case argumentsTooLarge
        case notAnObject
        case unknownParameter(String)
        case invalidType(parameter: String)
        case missingCommand
        case emptyCommand
        case commandTooLong
        case invalidTimeout
        case descriptionTooLong

        var errorDescription: String? {
            switch self {
            case .argumentsTooLarge:
                "The arguments are too large. Send a JSON object of at most 64 KB."
            case .notAnObject:
                "The arguments must be a JSON object with a \"command\" string."
            case .unknownParameter(let name):
                "Unknown parameter \"\(name)\". Use command, cwd, timeout or description."
            case .invalidType(let parameter):
                "\"\(parameter)\" must be \(parameter == "timeout" ? "an integer" : "a string")."
            case .missingCommand:
                "Provide a \"command\" string."
            case .emptyCommand:
                "\"command\" is empty."
            case .commandTooLong:
                "\"command\" is longer than \(maximumCommandLength) characters."
            case .invalidTimeout:
                "\"timeout\" must be an integer from \(timeoutRange.lowerBound) to \(timeoutRange.upperBound)."
            case .descriptionTooLong:
                "\"description\" is longer than \(maximumDescriptionLength) characters."
            }
        }
    }

    // MARK: - Result

    static func resultText(for result: ShellCommandResult, timeoutSeconds: Int) -> String {
        var text: String
        if result.didTimeOut {
            text = "Command timed out after \(timeoutSeconds) seconds."
        } else if let exitCode = result.exitCode {
            text = "Exit code: \(exitCode)"
        } else if let signal = result.terminationSignal {
            text = "Terminated by signal \(signal)"
        } else {
            text = "The command ended without reporting an exit code."
        }
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !output.isEmpty {
            text += "\n" + output
        }
        if result.truncatedOutputBytes > 0 {
            text += "\n[... \(result.truncatedOutputBytes) more bytes of output were not captured ...]"
        }
        return bounded(text)
    }

    /// Keeps the first 80% and the last 10% of an oversized result, with one line naming the gap
    /// and a temporary file holding the full output.
    static func bounded(_ text: String) -> String {
        let limit = DesktopCodingTools.resultCharacterLimit
        guard text.utf8.count > limit, text.count > limit else { return text }
        let headCount = limit * 4 / 5
        let tailCount = limit / 10
        let omitted = text.count - headCount - tailCount
        let logPath = Self.writeFullLog(text)
        let marker = "\n[... \(omitted) characters truncated ... full output saved to \(logPath.path)]\n"
        let head = text.prefix(headCount)
        let tail = text.suffix(tailCount)
        return head + marker + tail
    }

    /// Saves the full output of an oversized command to a temporary file so the model can read it
    /// back with `read`, and returns its location for the truncation notice.
    static func writeFullLog(_ text: String) -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jackfield-bash-\(UUID().uuidString).log")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

// MARK: - Argument values

/// One JSON value of the arguments object. Anything but a string, an integer or a boolean decodes
/// as `.other`, so every wrong type is rejected by the parameter's own check.
private nonisolated enum BashArgumentValue: Decodable {
    case string(String)
    case integer(Int)
    case boolean(Bool)
    case other

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) {
            self = .integer(number)
        } else if let flag = try? container.decode(Bool.self) {
            self = .boolean(flag)
        } else if let text = try? container.decode(String.self) {
            self = .string(text)
        } else {
            self = .other
        }
    }
}

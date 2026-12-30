//
//  GrepTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Searches files in the coding folder for a regular expression. Read-only: it never writes.
struct GrepTool: ChatToolProtocol {
    let workspace: DesktopWorkspace

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: BuiltInTool.grep.rawValue,
                description: "Search file contents in the coding folder with a regular expression and returns the " +
                    "matching lines, the files that match, or a count per file. Use it to find where something is " +
                    "defined or used. Text files only.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "pattern": ToolParameterProperty(
                            type: "string",
                            description: "Regular expression to search for, ICU syntax, case-sensitive by default."
                        ),
                        "path": ToolParameterProperty(
                            type: "string",
                            description: "File or folder to search, relative to the coding folder unless absolute " +
                                "inside it. Defaults to the coding folder."
                        ),
                        "glob": ToolParameterProperty(
                            type: "string",
                            description: "Only search files whose name matches this glob, such as `*.swift`."
                        ),
                        "output_mode": ToolParameterProperty(
                            type: "string",
                            description: "`content` returns matching lines, `files` returns file paths only, and " +
                                "`count` returns the number of matches per file. Defaults to `content`.",
                            enum: [GrepArguments.OutputMode.content.rawValue,
                                   GrepArguments.OutputMode.files.rawValue,
                                   GrepArguments.OutputMode.count.rawValue]
                        ),
                        "ignore_case": ToolParameterProperty(
                            type: "boolean",
                            description: "Match the pattern without regard to letter case. Defaults to false."
                        ),
                        "context_lines": ToolParameterProperty(
                            type: "integer",
                            description: "Lines of context to show before and after a match. From 0 to 5, " +
                                "defaults to 0."
                        ),
                        "include_ignored": ToolParameterProperty(
                            type: "boolean",
                            description: "Also search folders normally skipped, such as `.build`, `node_modules`, " +
                                "and files hidden by `.gitignore` files. Defaults to false."
                        )
                    ],
                    required: ["pattern"],
                    additionalProperties: .allowed(false)
                )
            )
        )
    }

    init(workspace: DesktopWorkspace) {
        self.workspace = workspace
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let parsed = try GrepArguments(arguments: arguments)
        let target = try workspace.resolve(parsed.path ?? "")
        guard FileManager.default.fileExists(atPath: target.path) else {
            throw ExecutionError.pathNotFound(parsed.path ?? "")
        }
        return ToolExecutionResult(text: try await GrepSearch(root: workspace.root).run(parsed, at: target))
    }

    enum ExecutionError: LocalizedError, Equatable {
        case invalidArguments
        case unknownArgument
        case invalidArgument(String)
        case blankPattern
        case patternTooLong
        case invalidRegex(String)
        case unsafeRegex(String)
        case invalidOutputMode
        case invalidContextLines
        case invalidGlob
        case pathNotFound(String)

        var errorDescription: String? {
            switch self {
            case .invalidArguments:
                "Provide a JSON object with a `pattern` string and valid optional arguments: `path`, `glob`, " +
                    "`output_mode`, `ignore_case`, `context_lines`, and `include_ignored`."
            case .unknownArgument:
                "`grep` accepts only `pattern`, `path`, `glob`, `output_mode`, `ignore_case`, `context_lines`, " +
                    "and `include_ignored`."
            case .invalidArgument(let name):
                "The `\(name)` argument of `grep` has the wrong type."
            case .blankPattern:
                "The `pattern` argument of `grep` must not be empty."
            case .patternTooLong:
                "The `pattern` argument of `grep` must be at most 1,000 characters."
            case .invalidRegex(let pattern):
                "The pattern `\(ToolOutputEscaping.escapingControls(in: pattern))` is not a valid regular expression. " +
                    "Check the escaping and parentheses, then try again."
            case .unsafeRegex(let pattern):
                "The pattern `\(ToolOutputEscaping.escapingControls(in: pattern))` repeats a group that already " +
                    "repeats, so it can run for minutes on one line. Use a simpler pattern, such as `a+` instead " +
                    "of `(a+)+`."
            case .invalidOutputMode:
                "The `output_mode` argument of `grep` must be `content`, `files`, or `count`."
            case .invalidContextLines:
                "The `context_lines` argument of `grep` must be a whole number from 0 to 5."
            case .invalidGlob:
                "The `glob` argument of `grep` must be a file name pattern such as `*.swift`. " +
                    "Use `*` and `?`; `**` and `/` are not allowed here, so use `path` to pick a folder."
            case .pathNotFound(let path):
                "Nothing exists at `\(ToolOutputEscaping.escapingControls(in: path))` in the coding folder. " +
                    "Check the path with `ls` or `glob`."
            }
        }
    }
}

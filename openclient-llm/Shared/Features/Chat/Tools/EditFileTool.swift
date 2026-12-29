//
//  EditFileTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Replaces exact text in one file of the coding folder. `old_string` must match the file exactly
/// once unless the model asks to replace every occurrence.
struct EditFileTool: ChatToolProtocol {
    nonisolated static let maxStringLength = 262_144
    nonisolated static let maxFileByteCount = 25 * 1_024 * 1_024

    let workspace: DesktopWorkspace
    let fileManager: FileManager

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: BuiltInTool.editFile.rawValue,
                description: "Replaces exact text in an existing file in the coding folder. " +
                    "Read the file first so old_string matches it exactly.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "file_path": ToolParameterProperty(
                            type: "string",
                            description: "Path of the file, relative to the coding folder unless absolute inside it"
                        ),
                        "old_string": ToolParameterProperty(
                            type: "string",
                            description: "Exact text to replace, including whitespace and indentation. " +
                                "Must match the file exactly once unless replace_all is true."
                        ),
                        "new_string": ToolParameterProperty(
                            type: "string",
                            description: "Replacement text."
                        ),
                        "replace_all": ToolParameterProperty(
                            type: "boolean",
                            description: "Replace every occurrence of old_string."
                        )
                    ],
                    required: ["file_path", "old_string", "new_string"],
                    additionalProperties: .allowed(false)
                )
            )
        )
    }

    init(workspace: DesktopWorkspace, fileManager: FileManager = .default) {
        self.workspace = workspace
        self.fileManager = fileManager
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let input = try Self.parse(arguments)
        let url = try workspace.resolve(input.filePath)
        let contents = try loadText(at: url)
        let matches = Self.occurrences(of: input.oldString, in: contents)
        let count = try Self.checkedCount(matches.count, replaceAll: input.replaceAll)
        let edited = Self.replacing(in: contents, matches: matches, newString: input.newString)
        try Data(edited.utf8).write(to: url, options: .atomic)
        let noun = count == 1 ? "replacement" : "replacements"
        return ToolExecutionResult(text: "Edited \(Self.relativePath(of: url, in: workspace)): \(count) \(noun).")
    }

    // MARK: - Private

    private struct Input {
        let filePath: String
        let oldString: String
        let newString: String
        let replaceAll: Bool
    }

    /// Validates every argument before anything touches the file system.
    private static func parse(_ arguments: String) throws -> Input {
        guard let data = arguments.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String: ArgumentValue].self, from: data) else {
            throw ExecutionError.invalidArguments
        }
        let allowed: Set<String> = ["file_path", "old_string", "new_string", "replace_all"]
        guard Set(raw.keys).isSubset(of: allowed) else { throw ExecutionError.invalidArguments }
        guard case .string(let filePath) = raw["file_path"],
              case .string(let oldString) = raw["old_string"],
              case .string(let newString) = raw["new_string"] else {
            throw ExecutionError.invalidArguments
        }
        let replaceAll: Bool
        if let value = raw["replace_all"] {
            guard case .boolean(let flag) = value else { throw ExecutionError.invalidArguments }
            replaceAll = flag
        } else {
            replaceAll = false
        }
        guard !filePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExecutionError.blankFilePath
        }
        guard oldString.count <= maxStringLength, newString.count <= maxStringLength else {
            throw ExecutionError.stringTooLong
        }
        guard !oldString.isEmpty else { throw ExecutionError.emptyOldString }
        guard oldString != newString else { throw ExecutionError.identicalStrings }
        return Input(filePath: filePath, oldString: oldString, newString: newString, replaceAll: replaceAll)
    }

    private func loadText(at url: URL) throws -> String {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw ExecutionError.fileNotFound
        }
        guard !isDirectory.boolValue else { throw ExecutionError.isDirectory }
        let size = try fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        let byteCount = size?.int64Value ?? 0
        guard byteCount <= Self.maxFileByteCount else { throw ExecutionError.fileTooLarge }
        let data = try Data(contentsOf: url)
        guard data.count <= Self.maxFileByteCount else { throw ExecutionError.fileTooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw ExecutionError.notUTF8 }
        return text
    }

    /// Occurrences of `old` in `text`, found with literal `range(of:)` and without regex.
    private static func occurrences(of old: String, in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while let found = text.range(of: old, options: .literal, range: searchStart..<text.endIndex) {
            ranges.append(found)
            searchStart = found.upperBound
        }
        return ranges
    }

    /// The occurrence count, once it is known to be unambiguous.
    private static func checkedCount(_ count: Int, replaceAll: Bool) throws -> Int {
        if count == 0 {
            throw ExecutionError.noMatch
        }
        if count > 1, !replaceAll {
            throw ExecutionError.ambiguousMatch(count: count)
        }
        return count
    }

    private static func replacing(in text: String, matches: [Range<String.Index>], newString: String) -> String {
        var result = String()
        var cursor = text.startIndex
        for range in matches {
            result += text[cursor..<range.lowerBound]
            result += newString
            cursor = range.upperBound
        }
        result += text[cursor...]
        return result
    }

    private static func relativePath(of url: URL, in workspace: DesktopWorkspace) -> String {
        let path = url.path
        guard path.hasPrefix(workspace.root.path + "/") else { return path }
        return String(path.dropFirst(workspace.root.path.count + 1))
    }

    private enum ArgumentValue: Decodable {
        case string(String)
        case boolean(Bool)
        case other

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                self = .string(string)
            } else if let flag = try? container.decode(Bool.self) {
                self = .boolean(flag)
            } else {
                self = .other
            }
        }
    }

    enum ExecutionError: LocalizedError {
        case invalidArguments
        case blankFilePath
        case stringTooLong
        case emptyOldString
        case identicalStrings
        case fileNotFound
        case isDirectory
        case fileTooLarge
        case notUTF8
        case noMatch
        case ambiguousMatch(count: Int)

        var errorDescription: String? {
            switch self {
            case .invalidArguments:
                "Provide a JSON object with file_path, old_string and new_string as strings, " +
                    "and replace_all only as a boolean. No other keys are allowed."
            case .blankFilePath:
                "file_path is empty. Give the path of the file to edit."
            case .stringTooLong:
                "old_string and new_string must each be at most \(EditFileTool.maxStringLength) characters."
            case .emptyOldString:
                "old_string is empty. Give the exact text to replace, or use the `write` tool to create a file."
            case .identicalStrings:
                "old_string and new_string are identical, so there is nothing to replace."
            case .fileNotFound:
                "The file does not exist. Use the `read` tool to check its path, or the `write` tool to create it."
            case .isDirectory:
                "The path is a folder. Give the path of a file to edit."
            case .fileTooLarge:
                "The file is larger than 25 MB and cannot be edited."
            case .notUTF8:
                "The file is not UTF-8 text and cannot be edited."
            case .noMatch:
                "old_string was not found in the file. Use the `read` tool to read the file first and copy the " +
                    "text exactly, including whitespace and indentation."
            case .ambiguousMatch(let count):
                "old_string was found \(count) times. Include more surrounding lines so it matches exactly " +
                    "once, or set replace_all to true to replace every occurrence."
            }
        }
    }
}

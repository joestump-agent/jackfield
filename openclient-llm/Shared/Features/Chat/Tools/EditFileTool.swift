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
    nonisolated static let maxArgumentsByteCount = 1_048_576 + 4_096

    let workspace: DesktopWorkspace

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

    init(workspace: DesktopWorkspace) {
        self.workspace = workspace
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let input = try Self.parse(arguments)
        let url = try workspace.resolve(input.filePath)
        let count = try await Self.apply(
            to: url, oldString: input.oldString, newString: input.newString,
            replaceAll: input.replaceAll
        )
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
        let data = arguments.data(using: .utf8)
        guard let data, data.count <= Self.maxArgumentsByteCount else { throw ExecutionError.argumentsTooLarge }
        guard let raw = try? JSONDecoder().decode([String: ArgumentValue].self, from: data) else {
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

    /// Reads, matches and writes the file off the main actor and reports how many replacements were made.
    @concurrent
    nonisolated static func apply(
        to url: URL, oldString: String, newString: String, replaceAll: Bool
    ) async throws -> Int {
        let fileManager = FileManager.default
        let text = try loadText(at: url)
        let usesCRLF = text.contains("\r\n")
        let old = Self.normalized(oldString, forCRLFFile: usesCRLF)
        let replacement = Self.normalized(newString, forCRLFFile: usesCRLF)
        let matches = Self.occurrences(of: old, in: text)
        let count = try Self.checkedCount(matches.count, replaceAll: replaceAll)
        let growth = Int64(count) * Int64(replacement.utf8.count) - Int64(count) * Int64(old.utf8.count)
        guard Int64(text.utf8.count) + growth <= Self.maxFileByteCount else {
            throw ExecutionError.resultTooLarge
        }
        let edited = Self.replacing(in: text, matches: matches, newString: replacement)
        let permissions = try fileManager.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        try Data(edited.utf8).write(to: url, options: .atomic)
        if let permissions {
            try fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }
        return count
    }

    private nonisolated static func loadText(at url: URL) throws -> String {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw ExecutionError.fileNotFound
        }
        guard !isDirectory.boolValue else { throw ExecutionError.isDirectory }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let limit = Self.maxFileByteCount + 1
        var data = Data()
        while data.count < limit {
            guard let chunk = try handle.read(upToCount: limit - data.count), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard data.count <= Self.maxFileByteCount else { throw ExecutionError.fileTooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw ExecutionError.notUTF8 }
        return text
    }

    /// Rewrites the line breaks in `text` to the file's convention before matching: a CRLF file turns
    /// bare `\n` into `\r\n`, and an LF file turns `\r\n` into `\n`.
    private nonisolated static func normalized(_ text: String, forCRLFFile usesCRLF: Bool) -> String {
        guard !text.isEmpty else { return text }
        guard usesCRLF else {
            guard text.contains("\r\n") else { return text }
            return text.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        }
        var result = String()
        var previous: Character?
        for character in text {
            if character == "\n", previous != "\r" {
                result.append("\r")
            }
            result.append(character)
            previous = character
        }
        return result
    }

    /// Occurrences of `old` in `text`, found with literal `range(of:)` and without regex.
    private nonisolated static func occurrences(of old: String, in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while let found = text.range(of: old, options: .literal, range: searchStart..<text.endIndex) {
            ranges.append(found)
            searchStart = found.upperBound
        }
        return ranges
    }

    /// The occurrence count, once it is known to be unambiguous.
    private nonisolated static func checkedCount(_ count: Int, replaceAll: Bool) throws -> Int {
        if count == 0 {
            throw ExecutionError.noMatch
        }
        if count > 1, !replaceAll {
            throw ExecutionError.ambiguousMatch(count: count)
        }
        return count
    }

    private nonisolated static func replacing(
        in text: String, matches: [Range<String.Index>], newString: String
    ) -> String {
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
        case resultTooLarge
        case argumentsTooLarge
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
            case .resultTooLarge:
                "The edited file would be larger than 25 MB and cannot be written. Use `bash` for anything else."
            case .argumentsTooLarge:
                "The arguments are larger than \(EditFileTool.maxArgumentsByteCount) bytes. Shorten old_string and new_string."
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

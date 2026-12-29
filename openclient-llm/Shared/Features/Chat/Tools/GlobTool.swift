//
//  GlobTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Finds files and folders in the coding folder whose relative path matches a glob pattern.
/// Read-only: it never skips hidden files, never descends into `.git`, and never follows symlinks.
struct GlobTool: ChatToolProtocol {
    /// Largest number of entries the walk visits before it stops.
    static let maxVisitedEntries = 10_000
    /// Largest number of matches returned.
    static let maxMatches = 200
    private nonisolated static let maxArgumentsBytes = 4_096
    private nonisolated static let moreMatchesMarker = "[... more matches not shown ...]"

    let workspace: DesktopWorkspace
    let fileManager: FileManager

    init(workspace: DesktopWorkspace, fileManager: FileManager = .default) {
        self.workspace = workspace
        self.fileManager = fileManager
    }

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: BuiltInTool.glob.rawValue,
                description: "Finds files and folders in the coding folder that match a glob pattern. " +
                    "Returns up to 200 relative paths sorted by name, folders with a trailing slash.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "pattern": ToolParameterProperty(
                            type: "string",
                            description: "Glob pattern such as `**/*.swift` or `README.md`. " +
                                "A pattern without a slash matches file names at any depth."
                        ),
                        "path": ToolParameterProperty(
                            type: "string",
                            description: "Folder to search, relative to the coding folder unless absolute inside it. " +
                                "Defaults to the coding folder."
                        )
                    ],
                    required: ["pattern"],
                    additionalProperties: .allowed(false)
                )
            )
        )
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let input = try Input(arguments: arguments)
        let pattern = try GlobPattern(input.pattern)
        let root = try workspace.resolve(input.path ?? "")
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory) else {
            throw ExecutionError.missingFolder(input.path ?? "")
        }
        guard isDirectory.boolValue else { throw ExecutionError.notAFolder(input.path ?? "") }
        let matches = collect(pattern: pattern, root: root)
        return ToolExecutionResult(text: Self.text(for: matches, pattern: input.pattern))
    }

    private func collect(pattern: GlobPattern, root: URL) -> (paths: [String], isTruncated: Bool) {
        guard let enumerator = fileManager.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [], errorHandler: nil
        ) else { return ([], false) }
        var paths: [String] = []
        var visited = 0
        var isTruncated = false
        while let url = enumerator.nextObject() as? URL {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if url.lastPathComponent == ".git", isDirectory {
                enumerator.skipDescendants()
                continue
            }
            guard paths.count < Self.maxMatches, visited < Self.maxVisitedEntries else {
                isTruncated = true
                break
            }
            visited += 1
            try? Task.checkCancellation()
            guard let relativePath = Self.relativePath(of: url, from: root) else { continue }
            if pattern.matches(relativePath: relativePath) {
                paths.append(isDirectory ? relativePath + "/" : relativePath)
            }
        }
        return (paths, isTruncated)
    }

    private static func relativePath(of url: URL, from root: URL) -> String? {
        let path = url.path
        guard path.hasPrefix(root.path + "/") else { return nil }
        return String(path.dropFirst(root.path.count + 1))
    }

    private static func text(
        for result: (paths: [String], isTruncated: Bool), pattern: String
    ) -> String {
        var lines = result.paths.sorted { $0.compare($1, options: .caseInsensitive) == .orderedAscending }
        var showsMarker = result.isTruncated
        while !lines.isEmpty, !fits(lines, showsMarker: showsMarker) {
            lines.removeLast()
            showsMarker = true
        }
        if showsMarker { lines.append(moreMatchesMarker) }
        guard !lines.isEmpty else { return "No matches for \(pattern)." }
        return lines.joined(separator: "\n")
    }

    private static func fits(_ lines: [String], showsMarker: Bool) -> Bool {
        var count = lines.joined(separator: "\n").count
        if showsMarker { count += moreMatchesMarker.count + 1 }
        return count <= DesktopCodingTools.resultCharacterLimit
    }

    // MARK: - Arguments

    private nonisolated struct Input {
        let pattern: String
        let path: String?

        init(arguments: String) throws {
            guard arguments.utf8.count <= GlobTool.maxArgumentsBytes,
                  let object = try? JSONDecoder().decode([String: ArgumentValue].self, from: Data(arguments.utf8)),
                  object.keys.allSatisfy({ $0 == "pattern" || $0 == "path" }),
                  case .string(let rawPattern)? = object["pattern"] else {
                throw ExecutionError.invalidArguments
            }
            let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty else { throw ExecutionError.invalidArguments }
            if case .string(let rawPath)? = object["path"] {
                let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty else { throw ExecutionError.invalidArguments }
                self.path = path
            } else {
                path = nil
            }
            self.pattern = pattern
        }
    }

    /// A tool argument that keeps only strings and treats every other JSON value as invalid.
    private nonisolated enum ArgumentValue: Decodable {
        case string(String)
        case other

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                self = .string(string)
            } else {
                self = .other
            }
        }
    }

    nonisolated enum ExecutionError: LocalizedError, Equatable {
        case invalidArguments
        case missingFolder(String)
        case notAFolder(String)

        var errorDescription: String? {
            switch self {
            case .invalidArguments:
                "Provide a JSON object with a required string `pattern` and an optional string `path`."
            case .missingFolder(let path):
                "The folder \"\(path)\" does not exist in the coding folder."
            case .notAFolder(let path):
                "The path \"\(path)\" is a file, not a folder. Search a folder instead."
            }
        }
    }
}

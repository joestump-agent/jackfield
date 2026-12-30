//
//  GlobTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Finds files and folders in the coding folder whose relative path matches a glob pattern.
/// Read-only: it never skips hidden files, skips the generated trees and `.gitignore`-ignored
/// entries by default, and never follows symlinks.
struct GlobTool: ChatToolProtocol {
    /// Largest number of entries the walk visits before it stops.
    nonisolated static let maxVisitedEntries = 10_000
    /// Largest number of matches returned.
    nonisolated static let maxMatches = 200
    /// Largest number of entries visited after the match cap is reached while looking for one more match.
    private nonisolated static let maxEntriesAfterCap = 1_000
    private nonisolated static let maxArgumentsBytes = 4_096
    private nonisolated static let moreMatchesMarker = "[... more matches not shown ...]"

    let workspace: DesktopWorkspace

    init(workspace: DesktopWorkspace) {
        self.workspace = workspace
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
                        ),
                        "include_ignored": ToolParameterProperty(
                            type: "boolean",
                            description: "Also list folders normally skipped, such as `.build`, `node_modules`, and " +
                                "entries hidden by `.gitignore` files. Defaults to false."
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
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else {
            throw ExecutionError.missingFolder(input.path ?? "")
        }
        guard isDirectory.boolValue else { throw ExecutionError.notAFolder(input.path ?? "") }
        let matches = try await Self.collect(
            pattern: pattern, root: root,
            walk: CodeSearchWalk(includeIgnored: input.includeIgnored, root: workspace.root)
        )
        return ToolExecutionResult(text: Self.text(for: matches, pattern: input.pattern))
    }

    /// Walks the folder off the main actor. The visited cap bounds the whole walk, not only the
    /// matches, so a folder with many entries still stops at the cap. Once the match cap is reached
    /// the walk keeps going for a bounded time, so the marker appears only when a further match
    /// really exists.
    @concurrent
    private static func collect(
        pattern: GlobPattern, root: URL, walk: CodeSearchWalk
    ) async throws -> (paths: [String], isTruncated: Bool) {
        let realRoot = realPath(of: root)
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [], errorHandler: nil
        ) else { return ([], false) }
        var paths: [String] = []
        var visited = 0
        var isTruncated = false
        var afterCap = 0
        var gitIgnoreCache: [String: GitIgnoreFile?] = [:]
        while let url = enumerator.nextObject() as? URL {
            if visited % 64 == 0 { try Task.checkCancellation() }
            visited += 1
            if visited > Self.maxVisitedEntries {
                isTruncated = true
                break
            }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if walk.skipsEntry(url, isDirectory: isDirectory, enumerator: enumerator, gitIgnoreCache: &gitIgnoreCache) {
                continue
            }
            guard let relativePath = Self.relativePath(of: url, realRoot: realRoot) else { continue }
            guard pattern.matches(relativePath: relativePath) else {
                if paths.count >= Self.maxMatches {
                    afterCap += 1
                    if afterCap >= Self.maxEntriesAfterCap { break }
                }
                continue
            }
            if paths.count >= Self.maxMatches {
                isTruncated = true
                break
            }
            paths.append(isDirectory ? relativePath + "/" : relativePath)
        }
        return (paths, isTruncated)
    }

    /// The path relative to the root, comparing real paths so a root under a symlinked ancestor
    /// (`/var` versus `/private/var`) still matches the entries the enumerator returns.
    private nonisolated static func relativePath(of url: URL, realRoot: String) -> String? {
        let path = realPath(of: url)
        guard path.hasPrefix(realRoot + "/") else { return nil }
        return String(path.dropFirst(realRoot.count + 1))
    }

    nonisolated private static func realPath(of url: URL) -> String {
        url.path.withCString { pointer in
            guard let resolved = realpath(pointer, nil) else { return url.path }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    private static func text(
        for result: (paths: [String], isTruncated: Bool), pattern: String
    ) -> String {
        var lines = result.paths
            .sorted { $0.compare($1, options: .caseInsensitive) == .orderedAscending }
            .map { ToolOutputEscaping.escapingControls(in: $0) }
        var showsMarker = result.isTruncated
        while !lines.isEmpty, !fits(lines, showsMarker: showsMarker) {
            lines.removeLast()
            showsMarker = true
        }
        if showsMarker { lines.append(moreMatchesMarker) }
        guard !lines.isEmpty else {
            return "No matches for \(ToolOutputEscaping.escapingControls(in: pattern))."
        }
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
        let includeIgnored: Bool

        init(arguments: String) throws {
            guard arguments.utf8.count <= GlobTool.maxArgumentsBytes,
                  let object = try? JSONDecoder().decode([String: ArgumentValue].self, from: Data(arguments.utf8)),
                  object.keys.allSatisfy({ $0 == "pattern" || $0 == "path" || $0 == "include_ignored" }),
                  case .string(let rawPattern)? = object["pattern"] else {
                throw ExecutionError.invalidArguments
            }
            let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty else { throw ExecutionError.invalidArguments }
            if let value = object["path"] {
                guard case .string(let rawPath) = value else { throw ExecutionError.invalidArguments }
                let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty else { throw ExecutionError.invalidArguments }
                self.path = path
            } else {
                path = nil
            }
            if let value = object["include_ignored"] {
                guard case .boolean(let flag) = value else { throw ExecutionError.invalidArguments }
                self.includeIgnored = flag
            } else {
                includeIgnored = false
            }
            self.pattern = pattern
        }
    }

    /// A tool argument that keeps strings and booleans and treats every other JSON value as invalid.
    private nonisolated enum ArgumentValue: Decodable {
        case string(String)
        case boolean(Bool)
        case other

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                self = .string(string)
            } else if let flag = try? container.decode(Bool.self) {
                // `JSONDecoder` accepts only a real JSON boolean here: a number such as `1`
                // fails to decode, so it falls through to `.other` and the argument is invalid.
                self = .boolean(flag)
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
                "Provide a JSON object with a required string `pattern`, an optional string `path`, " +
                    "and an optional boolean `include_ignored`."
            case .missingFolder(let path):
                "The folder \"\(ToolOutputEscaping.escapingControls(in: path))\" does not exist in the coding folder."
            case .notAFolder(let path):
                "The path \"\(ToolOutputEscaping.escapingControls(in: path))\" is a file, not a folder. " +
                    "Search a folder instead."
            }
        }
    }
}

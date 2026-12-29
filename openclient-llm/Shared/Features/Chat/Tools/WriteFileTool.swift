//
//  WriteFileTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Arguments

/// One validated `write` call. Built only by `WriteFileTool.arguments(from:)`.
nonisolated struct WriteFileArguments: Sendable, Equatable {
    let filePath: String
    let content: String
}

// MARK: - WriteFileToolError

/// Model-facing failures of the `write` tool. None carries file content.
nonisolated enum WriteFileToolError: LocalizedError, Equatable {
    case invalidArguments
    case missingContent
    case blankPath
    case contentTooLong(limit: Int)
    case isDirectory(path: String)
    case parentIsFile(path: String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            "write needs a JSON object with a file_path string and a content string, and no other keys."
        case .missingContent:
            "write needs a content string. Pass an empty string to empty the file."
        case .blankPath:
            "write needs a file_path that names a file in the coding folder."
        case .contentTooLong(let limit):
            "The content must be at most \(limit) characters. Split the file or write it in parts with edit."
        case .isDirectory(let path):
            "\(path) is a folder. write replaces files only; name the file to write."
        case .parentIsFile(let path):
            "\(path) is a file, so no folder can be created inside it. Choose another path."
        }
    }
}

// MARK: - WriteFileTool

/// Writes a whole file inside the coding folder, creating missing folders on the way. It
/// replaces whatever the file held, which is why it defaults to `ask`.
struct WriteFileTool: ChatToolProtocol {
    // MARK: - Properties

    nonisolated static let maximumContentLength = 262_144

    let workspace: DesktopWorkspace

    /// Immutable after init, and Foundation documents that FileManager's methods can be called
    /// safely from multiple threads, so it may cross into the concurrent write unguarded.
    nonisolated(unsafe) let fileManager: FileManager

    // MARK: - Init

    init(workspace: DesktopWorkspace, fileManager: FileManager = .default) {
        self.workspace = workspace
        self.fileManager = fileManager
    }

    // MARK: - ChatToolProtocol

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: BuiltInTool.writeFile.rawValue,
                description: "Creates a file in the coding folder or replaces an existing one with the full "
                    + "content given.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "file_path": ToolParameterProperty(
                            type: "string",
                            description: "Path of the file, relative to the coding folder unless absolute inside it. " +
                                "Parent folders are created."
                        ),
                        "content": ToolParameterProperty(
                            type: "string",
                            description: "Full content to write to the file, replacing whatever is there."
                        )
                    ],
                    required: ["file_path", "content"],
                    additionalProperties: .allowed(false)
                )
            )
        )
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let input = try Self.arguments(from: arguments)
        let url = try workspace.resolve(input.filePath)
        let data = Data(input.content.utf8)
        let relativePath = try await Self.write(
            data, to: url, in: workspace.root, displayPath: input.filePath, fileManager: fileManager
        )
        return ToolExecutionResult(
            text: "Wrote \(relativePath) (\(data.count) bytes, \(Self.lineCount(of: input.content)) lines)."
        )
    }

    // MARK: - Private

    /// All file system work for one call, off the main actor. Returns the path to report to the model.
    @concurrent
    nonisolated private static func write(
        _ data: Data, to url: URL, in root: URL, displayPath: String, fileManager: sending FileManager
    ) async throws -> String {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            throw WriteFileToolError.isDirectory(path: displayPath)
        }
        let folder = url.deletingLastPathComponent()
        if let fileAncestor = Self.fileAncestor(from: folder, to: root, fileManager: fileManager) {
            throw WriteFileToolError.parentIsFile(path: Self.relativePath(of: fileAncestor, in: root))
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let permissions = (try? fileManager.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber
        try data.write(to: url, options: .atomic)
        if let permissions {
            try fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }
        return Self.relativePath(of: url, in: root)
    }

    /// The nearest existing ancestor of `folder`, searched up to the workspace root, that is not a directory.
    nonisolated private static func fileAncestor(
        from folder: URL, to root: URL, fileManager: FileManager
    ) -> URL? {
        var candidate = folder
        while candidate.path != root.path, candidate.path != "/" {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                return candidate
            }
            candidate = candidate.deletingLastPathComponent()
        }
        return nil
    }

    /// Lines are split on `\n`; a trailing newline does not add an empty line.
    static func lineCount(of content: String) -> Int {
        guard !content.isEmpty else { return 0 }
        return content.split(separator: "\n", omittingEmptySubsequences: false).count
            - (content.hasSuffix("\n") ? 1 : 0)
    }

    /// The path as the model wrote it: relative to the workspace root, or the root name itself.
    nonisolated static func relativePath(of url: URL, in root: URL) -> String {
        url.path == root.path ? "." : String(url.path.dropFirst(root.path.count + 1))
    }
}

/// Decodes a JSON object with string values only. Any other value decodes as `.other`, so the
/// caller can tell a wrong type from a present string, and a non-object payload fails to decode.
private nonisolated enum WriteFileArgumentValue: Decodable {
    case string(String)
    case other

    init(from decoder: any Decoder) throws {
        if let string = try? decoder.singleValueContainer().decode(String.self) {
            self = .string(string)
        } else {
            self = .other
        }
    }
}

private extension WriteFileTool {
    static let filePathKey = "file_path"
    static let contentKey = "content"

    /// Validates the arguments before anything touches the file system.
    static func arguments(from arguments: String) throws -> WriteFileArguments {
        guard let object = try? JSONDecoder().decode([String: WriteFileArgumentValue].self, from: Data(arguments.utf8)),
              object.keys.allSatisfy({ $0 == filePathKey || $0 == contentKey }) else {
            throw WriteFileToolError.invalidArguments
        }
        let filePath = try stringValue(object[filePathKey])
        let content = try stringValue(object[contentKey])
        guard let content else { throw WriteFileToolError.missingContent }
        guard let filePath, !filePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WriteFileToolError.blankPath
        }
        guard content.count <= maximumContentLength else {
            throw WriteFileToolError.contentTooLong(limit: maximumContentLength)
        }
        return WriteFileArguments(filePath: filePath, content: content)
    }

    private static func stringValue(_ value: WriteFileArgumentValue?) throws -> String? {
        switch value {
        case .none: nil
        case .string(let string): string
        case .other: throw WriteFileToolError.invalidArguments
        }
    }
}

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
    let fileManager: FileManager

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
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            throw WriteFileToolError.isDirectory(path: input.filePath)
        }
        let data = Data(input.content.utf8)
        try write(data, to: url)
        let relativePath = Self.relativePath(of: url, in: workspace.root)
        return ToolExecutionResult(
            text: "Wrote \(relativePath) (\(data.count) bytes, \(Self.lineCount(of: input.content)) lines)."
        )
    }

    // MARK: - Private

    private func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            throw WriteFileToolError.parentIsFile(path: folder.path)
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Lines are split on `\n`; a trailing newline does not add an empty line.
    static func lineCount(of content: String) -> Int {
        guard !content.isEmpty else { return 0 }
        return content.split(separator: "\n", omittingEmptySubsequences: false).count
            - (content.hasSuffix("\n") ? 1 : 0)
    }

    /// The path as the model wrote it: relative to the workspace root, or the root name itself.
    static func relativePath(of url: URL, in root: URL) -> String {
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

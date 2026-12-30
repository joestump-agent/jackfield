//
//  ReadFileTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Reads a text file from the coding folder and returns its lines with line numbers.
struct ReadFileTool: ChatToolProtocol {
    nonisolated static let maxLineCount = 2_000
    nonisolated static let maxLineLength = 2_000
    nonisolated static let maxFileByteCount = 25 * 1_024 * 1_024
    nonisolated static let maxArgumentsByteCount = 4 * 1_024

    let workspace: DesktopWorkspace
    let fileManager: FileManager

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: BuiltInTool.readFile.rawValue,
                description: "Reads a text file from the coding folder and returns its lines with line numbers.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "file_path": ToolParameterProperty(
                            type: "string",
                            description: "Path of the file, relative to the coding folder unless absolute inside it"
                        ),
                        "offset": ToolParameterProperty(
                            type: "integer",
                            description: "First line to return, 1-based. Defaults to the start of the file"
                        ),
                        "limit": ToolParameterProperty(
                            type: "integer",
                            description: "Number of lines to return, at most 2000. Defaults to 2000"
                        )
                    ],
                    required: ["file_path"],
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
        let url = try workspace.resolve(input.path)
        let text = try await Self.load(
            at: url, offset: input.offset, limit: input.limit, header: relativePath(of: url)
        )
        return ToolExecutionResult(text: text)
    }

    // MARK: - Arguments

    private struct Input {
        let path: String
        let offset: Int?
        let limit: Int
    }

    /// Validates the whole argument object before anything touches the file system.
    private static func parse(_ arguments: String) throws -> Input {
        guard arguments.utf8.count <= maxArgumentsByteCount,
              let object = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any],
              Set(object.keys).isSubset(of: ["file_path", "offset", "limit"]),
              let path = object["file_path"] as? String else {
            throw ExecutionError.invalidArguments
        }
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExecutionError.invalidArguments
        }
        let offset = try wholeNumber(object["offset"], invalid: ExecutionError.invalidOffset)
        let limit = try wholeNumber(object["limit"], invalid: ExecutionError.invalidLimit)
        if let offset, offset < 1 { throw ExecutionError.invalidOffset }
        if let limit, !(1...maxLineCount).contains(limit) { throw ExecutionError.invalidLimit }
        return Input(path: path, offset: offset, limit: limit ?? maxLineCount)
    }

    /// Accepts only whole numbers: `1.5`, booleans and strings are rejected instead of coerced.
    private static func wholeNumber(_ value: Any?, invalid: ExecutionError) throws -> Int? {
        guard let value else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue.rounded() == number.doubleValue,
              abs(number.doubleValue) <= 1_000_000_000 else {
            throw invalid
        }
        return number.intValue
    }

    // MARK: - File access

    /// Reads, checks and renders the file off the main actor and returns the model-facing text.
    @concurrent
    nonisolated static func load(at url: URL, offset: Int?, limit: Int, header: String) async throws -> String {
        let data = try readData(at: url)
        guard !data.contains(0) else { throw ExecutionError.binary }
        let lines = splitLines(decodeText(data))
        if lines.isEmpty, offset == nil {
            return render(header: header, lines: [], firstLine: 1, totalLineCount: 0)
        }
        let first = offset ?? 1
        guard first <= lines.count else { throw ExecutionError.offsetPastEnd(lineCount: lines.count) }
        let window = Array(lines[(first - 1)..<min(lines.count, first - 1 + limit)])
        return render(
            header: header, lines: numbered(window, startingAt: first),
            firstLine: first, totalLineCount: lines.count
        )
    }

    /// Refuses anything that is not a regular file within the size cap, then reads at most one byte
    /// past the cap so a file that grew after the size check is still rejected.
    private nonisolated static func readData(at url: URL) throws -> Data {
        let fileManager = FileManager.default
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fileManager.attributesOfItem(atPath: url.path)
        } catch {
            throw ExecutionError.fileNotFound
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                throw ExecutionError.isDirectory
            }
            throw ExecutionError.fileNotFound
        }
        guard let size = attributes[.size] as? NSNumber, size.intValue <= maxFileByteCount else {
            throw ExecutionError.tooLarge
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let cap = maxFileByteCount + 1
        var data = Data()
        while data.count < cap {
            guard let chunk = try handle.read(upToCount: cap - data.count), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard data.count <= maxFileByteCount else { throw ExecutionError.tooLarge }
        return data
    }

    /// Decodes UTF-8 and replaces each invalid sequence with U+FFFD, as `String(decoding:as:)` would.
    private nonisolated static func decodeText(_ data: Data) -> String {
        var decoder = Unicode.UTF8()
        var iterator = data.makeIterator()
        var scalars: [Unicode.Scalar] = []
        while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar): scalars.append(scalar)
            case .emptyInput: return String(String.UnicodeScalarView(scalars))
            case .error: scalars.append("\u{FFFD}")
            }
        }
    }

    private func relativePath(of url: URL) -> String {
        let rootPath = workspace.root.path
        guard url.path.hasPrefix(rootPath + "/") else { return url.lastPathComponent }
        return String(url.path.dropFirst(rootPath.count + 1))
    }

    // MARK: - Formatting

    /// Splits on `\n` and `\r\n` in order, dropping the empty line a final line break would add.
    private nonisolated static func splitLines(_ text: String) -> [String] {
        var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    /// Numbers lines `cat -n` style: six right-aligned columns, a tab, then the text truncated with
    /// `...` inside the length cap.
    private nonisolated static func numbered(_ lines: [String], startingAt first: Int) -> [String] {
        lines.enumerated().map { index, line in
            let text = line.count > maxLineLength ? String(line.prefix(maxLineLength - 3)) + "..." : line
            return String(format: "%6ld\t", first + index) + text
        }
    }

    /// Joins the header and lines, cutting on a line boundary at the result limit and naming what
    /// was left out.
    private nonisolated static func render(
        header: String, lines: [String], firstLine: Int, totalLineCount: Int
    ) -> String {
        let marker = "[... %ld more lines ...]"
        var kept: [String] = []
        var length = header.count
        for line in lines {
            let remaining = totalLineCount - (firstLine - 1) - kept.count - 1
            let markerLength = remaining > 0 ? String(format: marker, remaining).count + 1 : 0
            guard length + line.count + 1 + markerLength <= DesktopCodingTools.resultCharacterLimit else { break }
            kept.append(line)
            length += line.count + 1
        }
        let omitted = totalLineCount - (firstLine - 1) - kept.count
        guard omitted > 0 else { return ([header] + kept).joined(separator: "\n") }
        return ([header] + kept + [String(format: marker, omitted)]).joined(separator: "\n")
    }
}

extension ReadFileTool {
    nonisolated enum ExecutionError: LocalizedError, Equatable {
        case invalidArguments
        case invalidOffset
        case invalidLimit
        case fileNotFound
        case isDirectory
        case tooLarge
        case binary
        case offsetPastEnd(lineCount: Int)

        var errorDescription: String? {
            switch self {
            case .invalidArguments:
                "Provide a JSON object with a `file_path` string and optional integer `offset` and `limit`."
            case .invalidOffset:
                "`offset` must be a whole number of 1 or more."
            case .invalidLimit:
                "`limit` must be a whole number from 1 to 2000."
            case .fileNotFound:
                "File not found. Check the path with `ls`."
            case .isDirectory:
                "The path is a folder, not a file. Use `ls` to list it."
            case .tooLarge:
                "File is larger than 25 MB and cannot be read. Use `bash` for anything else."
            case .binary:
                "File is binary and cannot be read as text. Use `bash` for anything else."
            case let .offsetPastEnd(lineCount):
                "File has only \(lineCount) \(lineCount == 1 ? "line" : "lines")."
            }
        }
    }
}

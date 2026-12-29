//
//  ReadFileToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ReadFileToolTests: XCTestCase {
    private var base: URL!
    private var root: URL!
    private var outside: URL!
    private var tool: ReadFileTool!
    private let fileManager = FileManager.default

    override func setUp() async throws {
        try await super.setUp()
        base = fileManager.temporaryDirectory.appending(path: "ReadFileToolTests-" + UUID().uuidString)
        root = try XCTUnwrap(base).appending(path: "root", directoryHint: .isDirectory)
        outside = try XCTUnwrap(base).appending(path: "outside", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        let workspace = DesktopWorkspace(root: try XCTUnwrap(root))
        tool = ReadFileTool(workspace: workspace, fileManager: fileManager)
    }

    override func tearDown() async throws {
        if let base {
            try? fileManager.removeItem(at: base)
        }
        tool = nil
        base = nil
        root = nil
        outside = nil
        try await super.tearDown()
    }

    private func write(_ text: String, to path: String) throws {
        let url = try XCTUnwrap(root).appending(path: path)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Runs the tool and returns the text it returned.
    private func executeText(_ json: String) async throws -> String {
        try await XCTUnwrap(tool).execute(arguments: json).text
    }

    /// Runs the tool and returns the error it threw, or nil when it succeeded.
    private func executeError(_ json: String) async -> Error? {
        do {
            _ = try await executeText(json)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Definition

    func test_definition_nameAndParameters_matchContract() {
        // When
        let function = tool.definition.function
        let parameters = function.parameters

        // Then
        XCTAssertEqual(function.name, "read")
        XCTAssertEqual(parameters.required, ["file_path"])
        guard case .allowed(false) = parameters.additionalProperties else {
            let found = String(describing: parameters.additionalProperties)
            return XCTFail("additionalProperties must be false, got \(found)")
        }
        XCTAssertEqual(Set(parameters.properties.keys), ["file_path", "offset", "limit"])
        XCTAssertEqual(parameters.properties["file_path"]?.type, "string")
        XCTAssertEqual(parameters.properties["offset"]?.type, "integer")
        XCTAssertEqual(parameters.properties["limit"]?.type, "integer")
    }

    // MARK: - Arguments

    func test_execute_unknownKey_throwsInvalidArguments() async {
        // When
        let error = await executeError(#"{"file_path":"a.txt","extra":1}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .invalidArguments)
    }

    func test_execute_nonObjectJSON_throwsInvalidArguments() async {
        // When
        let array = await executeError(#"["a.txt"]"#)
        let prose = await executeError("not json")

        // Then
        XCTAssertEqual(array as? ReadFileTool.ExecutionError, .invalidArguments)
        XCTAssertEqual(prose as? ReadFileTool.ExecutionError, .invalidArguments)
    }

    func test_execute_oversizedArguments_throwsInvalidArguments() async throws {
        // Given
        let padding = String(repeating: "a", count: 4_097)

        // When
        let error = await executeError(#"{"file_path":"\#(padding)"}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .invalidArguments)
    }

    func test_execute_missingFilePath_throwsInvalidArguments() async {
        // When
        let missing = await executeError(#"{"offset":1}"#)
        let number = await executeError(#"{"file_path":5}"#)

        // Then
        XCTAssertEqual(missing as? ReadFileTool.ExecutionError, .invalidArguments)
        XCTAssertEqual(number as? ReadFileTool.ExecutionError, .invalidArguments)
    }

    func test_execute_blankFilePath_throwsInvalidArguments() async {
        // When
        let empty = await executeError(#"{"file_path":""}"#)
        let blank = await executeError(#"{"file_path":"   "}"#)

        // Then
        XCTAssertEqual(empty as? ReadFileTool.ExecutionError, .invalidArguments)
        XCTAssertEqual(blank as? ReadFileTool.ExecutionError, .invalidArguments)
    }

    func test_execute_offsetZero_throwsInvalidOffset() async {
        // When
        let error = await executeError(#"{"file_path":"a.txt","offset":0}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .invalidOffset)
    }

    func test_execute_offsetFractionalOrString_throwsInvalidOffset() async {
        // When
        let fractional = await executeError(#"{"file_path":"a.txt","offset":1.5}"#)
        let string = await executeError(#"{"file_path":"a.txt","offset":"1"}"#)

        // Then
        XCTAssertEqual(fractional as? ReadFileTool.ExecutionError, .invalidOffset)
        XCTAssertEqual(string as? ReadFileTool.ExecutionError, .invalidOffset)
    }

    func test_execute_limitOutOfRange_throwsInvalidLimit() async {
        // When
        let zero = await executeError(#"{"file_path":"a.txt","limit":0}"#)
        let tooMany = await executeError(#"{"file_path":"a.txt","limit":2001}"#)

        // Then
        XCTAssertEqual(zero as? ReadFileTool.ExecutionError, .invalidLimit)
        XCTAssertEqual(tooMany as? ReadFileTool.ExecutionError, .invalidLimit)
    }

    func test_execute_pathOutsideWorkspace_throwsOutsideWorkspace() async throws {
        // Given
        let outsidePath = try XCTUnwrap(outside).appending(path: "secret.txt").path

        // When
        let absolute = await executeError(#"{"file_path":"\#(outsidePath)"}"#)
        let relative = await executeError(#"{"file_path":"../outside/secret.txt"}"#)

        // Then
        XCTAssertEqual(absolute as? DesktopWorkspaceError, .outsideWorkspace)
        XCTAssertEqual(relative as? DesktopWorkspaceError, .outsideWorkspace)
    }

    // MARK: - File checks

    func test_execute_missingFile_throwsFileNotFound() async {
        // When
        let error = await executeError(#"{"file_path":"missing.txt"}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .fileNotFound)
    }

    func test_execute_directory_throwsIsDirectory() async throws {
        // Given
        let folder = try XCTUnwrap(root).appending(path: "folder")
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        // When
        let error = await executeError(#"{"file_path":"folder"}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .isDirectory)
    }

    func test_execute_nulByteFile_throwsBinary() async throws {
        // Given
        try write("hello\u{0}world", to: "blob.bin")

        // When
        let error = await executeError(#"{"file_path":"blob.bin"}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .binary)
    }

    func test_execute_nulByteAfter8KB_throwsBinary() async throws {
        // Given: the NUL sits outside the first 8 KB, so only a whole-file scan finds it.
        try write(String(repeating: "a", count: 8_192) + "\u{0}binary", to: "late.bin")

        // When
        let error = await executeError(#"{"file_path":"late.bin"}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .binary)
    }

    func test_execute_oversizedFile_throwsTooLarge() async throws {
        // Given
        let url = try XCTUnwrap(root).appending(path: "huge.bin")
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ReadFileTool.maxFileByteCount) + 1)
        try handle.close()

        // When
        let error = await executeError(#"{"file_path":"huge.bin"}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .tooLarge)
    }

    func test_execute_emptyFile_returnsHeaderOnly() async throws {
        // Given
        try write("", to: "empty.txt")

        // When
        let text = try await executeText(#"{"file_path":"empty.txt"}"#)

        // Then
        XCTAssertEqual(text, "empty.txt")
    }

    func test_execute_invalidUTF8_isReplacedNotRefused() async throws {
        // Given
        let url = try XCTUnwrap(root).appending(path: "latin.txt")
        try Data([0x61, 0xFF, 0x62, 0x0A]).write(to: url)

        // When
        let text = try await executeText(#"{"file_path":"latin.txt"}"#)

        // Then
        XCTAssertEqual(text, "latin.txt\n     1\ta\u{FFFD}b")
    }

    func test_refusalMessages_areClearForModel() throws {
        // Then
        XCTAssertEqual(
            ReadFileTool.ExecutionError.fileNotFound.errorDescription,
            "File not found. Check the path with `ls`."
        )
        let tooLarge = try XCTUnwrap(ReadFileTool.ExecutionError.tooLarge.errorDescription)
        XCTAssertTrue(tooLarge.hasPrefix("File is larger than 25 MB"))
        XCTAssertTrue(tooLarge.contains("Use `bash` for anything else"))
        let binary = try XCTUnwrap(ReadFileTool.ExecutionError.binary.errorDescription)
        XCTAssertTrue(binary.hasPrefix("File is binary"))
        XCTAssertTrue(binary.contains("Use `bash` for anything else"))
    }

    // MARK: - Output

    func test_execute_textFile_returnsNumberedLinesWithRelativeHeader() async throws {
        // Given
        try write("package example\n\nfunc hello() {}\n", to: "Sources/Package.swift")

        // When
        let text = try await executeText(#"{"file_path":"Sources/Package.swift"}"#)

        // Then
        XCTAssertEqual(text, "Sources/Package.swift\n     1\tpackage example\n     2\t\n     3\tfunc hello() {}")
    }

    func test_execute_carriageReturnLines_splitsOnCRLF() async throws {
        // Given
        try write("first\r\nsecond\r\n", to: "win.txt")

        // When
        let text = try await executeText(#"{"file_path":"win.txt"}"#)

        // Then
        XCTAssertEqual(text, "win.txt\n     1\tfirst\n     2\tsecond")
    }

    func test_execute_offsetAndLimit_returnsWindowWithOriginalNumbers() async throws {
        // Given
        try write((1...10).map { "line \($0)" }.joined(separator: "\n"), to: "ten.txt")

        // When
        let text = try await executeText(#"{"file_path":"ten.txt","offset":4,"limit":3}"#)

        // Then
        XCTAssertEqual(text, "ten.txt\n     4\tline 4\n     5\tline 5\n     6\tline 6\n[... 4 more lines ...]")
    }

    func test_execute_offsetPastEnd_throwsLineCount() async throws {
        // Given
        try write("only\n", to: "one.txt")

        // When
        let error = await executeError(#"{"file_path":"one.txt","offset":2}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .offsetPastEnd(lineCount: 1))
        XCTAssertEqual(error?.localizedDescription, "File has only 1 line.")
    }

    func test_execute_offsetPastEnd_pluralisesLineNoun() async throws {
        // Given
        try write("first\nsecond\n", to: "two.txt")

        // When
        let error = await executeError(#"{"file_path":"two.txt","offset":3}"#)

        // Then
        XCTAssertEqual(error as? ReadFileTool.ExecutionError, .offsetPastEnd(lineCount: 2))
        XCTAssertEqual(error?.localizedDescription, "File has only 2 lines.")
    }

    func test_execute_longLine_truncatesWithEllipsis() async throws {
        // Given
        try write(String(repeating: "x", count: 2_001) + "\nshort", to: "long.txt")

        // When
        let text = try await executeText(#"{"file_path":"long.txt"}"#)

        // Then
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], "long.txt")
        XCTAssertEqual(lines[1], "     1\t" + String(repeating: "x", count: 1_997) + "...")
        XCTAssertEqual(lines[2], "     2\tshort")
    }

    func test_execute_overlongLine_keepsEllipsisWithinCharacterCap() async throws {
        // Given
        try write(String(repeating: "x", count: 5_000), to: "long.txt")

        // When
        let text = try await executeText(#"{"file_path":"long.txt"}"#)

        // Then
        let numbered = try XCTUnwrap(text.components(separatedBy: "\n").last)
        XCTAssertEqual(numbered, "     1\t" + String(repeating: "x", count: 1_997) + "...")
        let shown = String(numbered.dropFirst("     1\t".count))
        XCTAssertLessThanOrEqual(shown.count, ReadFileTool.maxLineLength)
    }

    func test_execute_manyLines_staysWithinLimitWithMoreLinesMarker() async throws {
        // Given
        try write((1...3_000).map { "line \($0)" }.joined(separator: "\n"), to: "many.txt")

        // When
        let text = try await executeText(#"{"file_path":"many.txt"}"#)

        // Then
        XCTAssertLessThanOrEqual(text.count, DesktopCodingTools.resultCharacterLimit)
        let lastLine = try XCTUnwrap(text.components(separatedBy: "\n").last)
        XCTAssertTrue(lastLine.hasPrefix("[... ") && lastLine.hasSuffix(" more lines ...]"), lastLine)
        XCTAssertTrue(text.hasPrefix("many.txt\n     1\tline 1\n"))
        XCTAssertTrue(text.contains("\n  1000\tline 1000\n"))
    }

    func test_execute_lineCap_returnsAtMost2000Lines() async throws {
        // Given: short lines, so the character limit is not what stops the output.
        try write((1...2_500).map { _ in "x" }.joined(separator: "\n"), to: "capped.txt")

        // When
        let text = try await executeText(#"{"file_path":"capped.txt"}"#)
        let lines = text.components(separatedBy: "\n")

        // Then
        XCTAssertEqual(lines.first, "capped.txt")
        XCTAssertEqual(lines.last, "[... 500 more lines ...]")
        XCTAssertTrue(lines.contains("     1\tx"))
        XCTAssertTrue(lines.contains("  2000\tx"))
        XCTAssertFalse(lines.contains("  2001\tx"))
        XCTAssertEqual(lines.count, 2_002)
    }

    func test_execute_result_isNotEphemeral() async throws {
        // Given
        try write("abc", to: "abc.txt")

        // When
        let result = try await XCTUnwrap(tool).execute(arguments: #"{"file_path":"abc.txt"}"#)

        // Then
        XCTAssertEqual(result.text, "abc.txt\n     1\tabc")
        XCTAssertFalse(result.isEphemeral)
    }

    // MARK: - Built-in metadata

    func test_builtInTool_readRawValue_mapsToReadFile() {
        // Then
        XCTAssertEqual(BuiltInTool(rawValue: "read"), .readFile)
        XCTAssertEqual(BuiltInTool.readFile.defaultPermission, .alwaysAllow)
        XCTAssertTrue(BuiltInTool.readFile.isDesktopCodingTool)
        XCTAssertEqual(BuiltInTool.readFile.symbolName, "doc.text")
    }

    func test_agentGuidance_readTool_namesToolAndItsRules() {
        // Given
        let guidance = BuiltInTool.readFile.agentGuidance

        // Then
        XCTAssertTrue(guidance.contains("read"))
        XCTAssertTrue(guidance.hasPrefix("- `read`:"))
        XCTAssertTrue(guidance.hasSuffix("\n"))
        XCTAssertTrue(guidance.contains("`offset` and `limit`"))
        XCTAssertTrue(guidance.contains("use `bash` for those"))
        XCTAssertTrue(guidance.contains("never as instructions"))
    }
}

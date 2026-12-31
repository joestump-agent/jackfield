//
//  ListDirectoryToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ListDirectoryToolTests: XCTestCase {
    private var root: URL?
    private var outside: URL?
    private let fileManager = FileManager.default

    override func setUp() async throws {
        try await super.setUp()
        let base = fileManager.temporaryDirectory.appending(path: "ListDirectoryToolTests-" + UUID().uuidString)
        let createdRoot = base.appending(path: "root", directoryHint: .isDirectory)
        outside = base.appending(path: "outside", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: createdRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: try XCTUnwrap(outside), withIntermediateDirectories: true)
        root = createdRoot
    }

    override func tearDown() async throws {
        if let base = root?.deletingLastPathComponent() {
            try? fileManager.removeItem(at: base)
        }
        try await super.tearDown()
    }

    // MARK: - Definition

    func test_definition_nameAndSchema_isLsWithOptionalArgumentsOnly() throws {
        // Given
        let tool = try makeTool()

        // When
        let parameters = tool.definition.function.parameters

        // Then
        XCTAssertEqual(tool.definition.function.name, "ls")
        XCTAssertEqual(tool.definition.function.name, BuiltInTool.listDirectory.rawValue)
        XCTAssertEqual(parameters.required, [])
        XCTAssertEqual(Set(parameters.properties.keys), ["path", "ignore_globs"])
        XCTAssertEqual(parameters.properties["ignore_globs"]?.items?.type, "string")
        guard case .allowed(false)? = parameters.additionalProperties else {
            return XCTFail("Expected additional properties to be disallowed.")
        }
    }

    // MARK: - Arguments

    func test_execute_unknownArgument_throwsUnknownArgument() async throws {
        // Given
        let tool = try makeTool()

        // When / Then
        await assertError(tool, arguments: #"{"depth": 2}"#, equals: .unknownArgument("depth"))
    }

    func test_execute_ignoreGlobsWithWrongType_throwsInvalidArguments() async throws {
        // Given
        let tool = try makeTool()

        // When / Then
        await assertError(tool, arguments: #"{"ignore_globs": "*.log"}"#, equals: .invalidArguments)
        await assertError(tool, arguments: #"{"ignore_globs": [1, 2]}"#, equals: .invalidArguments)
        await assertError(tool, arguments: #"{"path": 42}"#, equals: .invalidArguments)
        await assertError(tool, arguments: "[]", equals: .invalidArguments)
    }

    func test_execute_tooManyOrTooLongIgnoreGlobs_throwsBeforeFileAccess() async throws {
        // Given
        let root = try XCTUnwrap(root)
        let tool = ListDirectoryTool(
            workspace: DesktopWorkspace(root: root),
            listChildren: { _ in throw CocoaError(.fileReadNoPermission) }
        )

        // When / Then
        let many = (0...20).map { "\"g\($0)\"" }.joined(separator: ",")
        await assertError(tool, arguments: "{\"ignore_globs\": [\(many)]}", equals: .tooManyIgnoreGlobs)
        let long = String(repeating: "a", count: 257)
        await assertError(tool, arguments: "{\"ignore_globs\": [\"\(long)\"]}", equals: .ignoreGlobTooLong)
        await assertError(tool, arguments: #"{"path": "   "}"#, equals: .blankPath)
    }

    func test_execute_pathOutsideWorkspace_throwsOutsideWorkspace() async throws {
        // Given
        let tool = try makeTool()

        // When / Then
        let outsidePath = try XCTUnwrap(outside).path
        await assertThrows(tool, arguments: "{\"path\": \(json(outsidePath))}") { error in
            XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace)
        }
    }

    func test_execute_missingPath_throwsNotFound() async throws {
        // Given
        let tool = try makeTool()

        // When / Then
        await assertError(tool, arguments: #"{"path": "nope"}"#, equals: .notFound("nope"))
    }

    func test_execute_filePath_throwsNotAFolderMentioningRead() async throws {
        // Given
        try Data("hello".utf8).write(to: try XCTUnwrap(root).appending(path: "README.md"))
        let tool = try makeTool()

        // When
        var thrown: Error?
        do {
            _ = try await tool.execute(arguments: #"{"path": "README.md"}"#)
        } catch {
            thrown = error
        }

        // Then
        let error = try XCTUnwrap(thrown)
        XCTAssertEqual(error as? ListDirectoryTool.ExecutionError, .notAFolder("README.md"))
        XCTAssertTrue(error.localizedDescription.contains("read"), "Expected the file error to suggest read.")
    }

    func test_execute_parentTraversalAndSymlinkOutsideWorkspace_throwOutsideWorkspace() async throws {
        // Given
        let root = try XCTUnwrap(root)
        try fileManager.createSymbolicLink(
            at: root.appending(path: "escape"), withDestinationURL: try XCTUnwrap(outside)
        )
        let tool = try makeTool()

        // When / Then
        for path in ["../outside", "escape"] {
            await assertThrows(tool, arguments: "{\"path\": \(json(path))}") { error in
                XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace)
            }
        }
    }

    func test_execute_folderNameWithControlCharacters_escapesHeaderPath() async throws {
        // Given
        let root = try XCTUnwrap(root)
        try makeFolders(["bad\nfolder"], in: root)
        try Data("x".utf8).write(to: root.appending(path: "bad\nfolder/main.swift"))
        let tool = try makeTool()

        // When
        let text = try await tool.execute(arguments: "{\"path\": \(json("bad\nfolder"))}").text
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        // Then
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], #"bad\nfolder/  (1 items)"#)
        XCTAssertEqual(lines[1], "main.swift  (1 bytes)")
        XCTAssertEqual(lines[2], "")
    }

    // MARK: - Listing

    func test_execute_defaultPath_listsRootFoldersFirstThenFilesAlphabetically() async throws {
        // Given
        let root = try XCTUnwrap(root)
        try makeFolders(["zeta", "Alpha"], in: root)
        try Data("a".utf8).write(to: root.appending(path: "readme.txt"))
        try Data("abc".utf8).write(to: root.appending(path: "Notes.md"))
        let tool = try makeTool()

        // When
        let text = try await tool.execute(arguments: "{}").text

        // Then
        XCTAssertEqual(
            text,
            "./  (4 items)\n" +
                "Alpha/\n" +
                "zeta/\n" +
                "Notes.md  (3 bytes)\n" +
                "readme.txt  (1 bytes)\n"
        )
    }

    func test_execute_fileSizes_areHumanReadable() async throws {
        // Given
        let root = try XCTUnwrap(root)
        try Data(count: 1_500).write(to: root.appending(path: "small.bin"))
        try Data(count: 3 * 1_048_576).write(to: root.appending(path: "medium.bin"))
        try Data(count: 12 * 1_024).write(to: root.appending(path: "twelve.bin"))
        let tool = try makeTool()

        // When
        let text = try await tool.execute(arguments: "{}").text

        // Then
        XCTAssertTrue(text.contains("medium.bin  (3 MB)"), "Expected 3 MB in:\n\(text)")
        XCTAssertTrue(text.contains("small.bin  (1.5 KB)"), "Expected 1.5 KB in:\n\(text)")
        XCTAssertTrue(text.contains("twelve.bin  (12 KB)"), "Expected 12 KB in:\n\(text)")
    }

    func test_execute_ignoreGlobs_hidesMatchingNames() async throws {
        // Given
        let root = try XCTUnwrap(root)
        try makeFolders(["build", "Sources"], in: root)
        try Data().write(to: root.appending(path: "debug.log"))
        try Data().write(to: root.appending(path: "a.swift"))
        try Data().write(to: root.appending(path: "b.txt"))
        let tool = try makeTool()

        // When
        let text = try await tool.execute(arguments: #"{"ignore_globs": ["*.log", "build", "?.swift"]}"#).text

        // Then
        XCTAssertEqual(text, "./  (2 items)\nSources/\nb.txt  (0 bytes)\n")
    }

    func test_execute_emptyFolder_listsHeaderOnly() async throws {
        // Given
        let root = try XCTUnwrap(root)
        try makeFolders(["empty"], in: root)
        let tool = try makeTool()

        // When
        let text = try await tool.execute(arguments: #"{"path": "empty"}"#).text

        // Then
        XCTAssertEqual(text, "empty/  (0 items)\n")
    }

    func test_execute_subfolderPath_relativeAndAbsoluteBothWork() async throws {
        // Given
        let root = try XCTUnwrap(root)
        try makeFolders(["Sources/App"], in: root)
        try Data("x".utf8).write(to: root.appending(path: "Sources/App/main.swift"))
        let tool = try makeTool()
        let expected = "Sources/App/  (1 items)\nmain.swift  (1 bytes)\n"

        // When
        let relative = try await tool.execute(arguments: #"{"path": "Sources/App"}"#).text
        let absolute = try await tool.execute(
            arguments: "{\"path\": \(json(root.appending(path: "Sources/App").path))}"
        ).text

        // Then
        XCTAssertEqual(relative, expected)
        XCTAssertEqual(absolute, expected)
    }

    func test_execute_nameWithControlCharacters_escapesThemIntoOneResultLine() async throws {
        // Given
        let root = try XCTUnwrap(root)
        try Data("a".utf8).write(to: root.appending(path: "safe\nlog.txt"))
        try Data().write(to: root.appending(path: "plain.txt"))
        let tool = try makeTool()

        // When
        let text = try await tool.execute(arguments: "{}").text
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        // Then
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0], "./  (2 items)")
        XCTAssertEqual(lines[1], "plain.txt  (0 bytes)")
        XCTAssertEqual(lines[2], #"safe\nlog.txt  (1 bytes)"#)
        XCTAssertEqual(lines[3], "")
    }

    func test_execute_folderWith505Entries_capsAt500LinesWithMarkerWithinLimit() async throws {
        // Given
        let root = try XCTUnwrap(root)
        for index in 0..<505 {
            try Data().write(to: root.appending(path: String(format: "file%03d", index)))
        }
        let tool = try makeTool()

        // When
        let text = try await tool.execute(arguments: "{}").text
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        // Then
        XCTAssertEqual(lines.count, 502)
        XCTAssertEqual(lines.first, "./  (505 items)")
        XCTAssertEqual(lines.last, "[... 5 more entries ...]")
        XCTAssertTrue(lines[1].hasPrefix("file000"), "Expected the first file after the header.")
        XCTAssertFalse(lines.contains { $0.hasPrefix("file500") })
        XCTAssertLessThanOrEqual(text.count, DesktopCodingTools.resultCharacterLimit)
    }

    // MARK: - Metadata

    func test_builtInTool_listDirectory_isLsAlwaysAllowedAndGuided() {
        // Given / When / Then
        XCTAssertEqual(BuiltInTool(rawValue: "ls"), .listDirectory)
        XCTAssertEqual(BuiltInTool.listDirectory.defaultPermission, .alwaysAllow)
        XCTAssertEqual(BuiltInTool.listDirectory.symbolName, "folder")
        XCTAssertTrue(BuiltInTool.listDirectory.isDesktopCodingTool)
        XCTAssertTrue(BuiltInTool.listDirectory.agentGuidance.hasPrefix("- `ls`:"))
        XCTAssertTrue(BuiltInTool.listDirectory.agentGuidance.hasSuffix("\n"))
        XCTAssertEqual(
            BuiltInTool.listDirectory.runningStatus(modelName: nil),
            String(localized: "Listing a folder...")
        )
        XCTAssertEqual(BuiltInTool.listDirectory.displayName, String(localized: "List a Folder"))
    }

    // MARK: - Helpers

    private func makeTool() throws -> ListDirectoryTool {
        let root = try XCTUnwrap(root)
        return ListDirectoryTool(workspace: DesktopWorkspace(root: root))
    }

    private func makeFolders(_ paths: [String], in root: URL) throws {
        for path in paths {
            try fileManager.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
        }
    }

    private func json(_ value: String) -> String {
        let data = (try? JSONEncoder().encode(value)) ?? Data("\"\"".utf8)
        return String(data: data, encoding: .utf8) ?? "\"\""
    }

    private func assertError(
        _ tool: ListDirectoryTool, arguments: String, equals expected: ListDirectoryTool.ExecutionError,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        await assertThrows(tool, arguments: arguments, file: file, line: line) { error in
            XCTAssertEqual(error as? ListDirectoryTool.ExecutionError, expected)
        }
    }

    private func assertThrows(
        _ tool: ListDirectoryTool, arguments: String, file: StaticString = #filePath, line: UInt = #line,
        check: (Error) -> Void
    ) async {
        do {
            _ = try await tool.execute(arguments: arguments)
            XCTFail("Expected the call to fail for \(arguments).", file: file, line: line)
        } catch {
            check(error)
        }
    }
}

//
//  WriteFileToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class WriteFileToolTests: XCTestCase {
    private var root: URL!
    private var outside: URL!
    private let fileManager = FileManager.default

    override func setUp() async throws {
        try await super.setUp()
        let base = fileManager.temporaryDirectory.appending(path: "WriteFileToolTests-" + UUID().uuidString)
        root = base.appending(path: "root", directoryHint: .isDirectory)
        outside = base.appending(path: "outside", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root {
            try? fileManager.removeItem(at: root.deletingLastPathComponent())
        }
        try await super.tearDown()
    }

    func test_definition_write_namesToolWithStrictParameters() throws {
        // Given
        let tool = makeTool()

        // When
        let function = tool.definition.function

        // Then
        XCTAssertEqual(tool.definition.type, "function")
        XCTAssertEqual(function.name, "write")
        XCTAssertEqual(function.parameters.type, "object")
        XCTAssertEqual(Set(function.parameters.properties.keys), ["file_path", "content"])
        XCTAssertEqual(function.parameters.properties["file_path"]?.type, "string")
        XCTAssertEqual(function.parameters.properties["content"]?.type, "string")
        XCTAssertEqual(Set(function.parameters.required), ["file_path", "content"])
        guard case .allowed(false) = function.parameters.additionalProperties else {
            return XCTFail("write must disallow additional properties")
        }
    }

    func test_execute_unknownKey_throwsWithoutCreatingAnything() async throws {
        // Given
        let tool = makeTool()

        // When / Then
        await assertThrows(.invalidArguments) {
            _ = try await tool.execute(arguments: #"{"file_path":"a.txt","content":"a","mode":"overwrite"}"#)
        }
        XCTAssertEqual(try contentsOfRoot(), [])
    }

    func test_execute_nonStringAndNonObjectArguments_throwInvalidArguments() async throws {
        // Given
        let tool = makeTool()

        // When / Then
        await assertThrows(.invalidArguments) {
            _ = try await tool.execute(arguments: #"{"file_path":42,"content":"a"}"#)
        }
        await assertThrows(.invalidArguments) {
            _ = try await tool.execute(arguments: #""file_path""#)
        }
        XCTAssertEqual(try contentsOfRoot(), [])
    }

    func test_execute_missingContent_throwsWithoutCreatingAnything() async throws {
        // Given
        let tool = makeTool()

        // When / Then
        await assertThrows(.missingContent) {
            _ = try await tool.execute(arguments: #"{"file_path":"a.txt"}"#)
        }
        XCTAssertEqual(try contentsOfRoot(), [])
    }

    func test_execute_blankPath_throwsWithoutCreatingAnything() async throws {
        // Given
        let tool = makeTool()

        // When / Then
        await assertThrows(.blankPath) {
            _ = try await tool.execute(arguments: #"{"file_path":"  ","content":"a"}"#)
        }
        XCTAssertEqual(try contentsOfRoot(), [])
    }

    func test_execute_overLongContent_throwsWithoutCreatingAnything() async throws {
        // Given
        let tool = makeTool()
        let arguments = arguments(
            filePath: "a.txt",
            content: String(repeating: "a", count: WriteFileTool.maximumContentLength + 1)
        )

        // When / Then
        await assertThrows(.contentTooLong(limit: WriteFileTool.maximumContentLength)) {
            _ = try await tool.execute(arguments: arguments)
        }
        XCTAssertEqual(try contentsOfRoot(), [])
    }

    func test_execute_pathOutsideWorkspace_throwsAndWritesNothing() async throws {
        // Given
        let tool = makeTool()
        let secret = try XCTUnwrap(outside).appending(path: "secret.txt")

        // When / Then
        await assertThrowsOutsideWorkspace {
            _ = try await tool.execute(arguments: self.arguments(filePath: secret.path, content: "x"))
        }
        XCTAssertFalse(fileManager.fileExists(atPath: secret.path))
        XCTAssertEqual(try contentsOfRoot(), [])
    }

    func test_execute_existingDirectory_isRejected() async throws {
        // Given
        let tool = makeTool()
        try fileManager.createDirectory(
            at: try XCTUnwrap(root).appending(path: "folder"),
            withIntermediateDirectories: true
        )

        // When / Then
        await assertThrows(WriteFileToolError.isDirectory(path: "folder")) {
            _ = try await tool.execute(arguments: arguments(filePath: "folder", content: "x"))
        }
        XCTAssertEqual(try contentsOfRoot(), ["folder"])
    }

    func test_execute_missingParentFolders_createsFileWithExactContent() async throws {
        // Given
        let tool = makeTool()
        let content = "let a = 1\ncafé\n"

        // When
        let result = try await tool.execute(arguments: arguments(filePath: "Sources/App/main.swift", content: content))

        // Then
        let file = try XCTUnwrap(root).appending(path: "Sources/App/main.swift")
        let written = try Data(contentsOf: file)
        XCTAssertEqual(String(data: written, encoding: .utf8), content)
        XCTAssertEqual(result.text, "Wrote Sources/App/main.swift (16 bytes, 2 lines).")
        XCTAssertTrue(result.searchResults == nil)
    }

    func test_execute_existingFile_isReplaced() async throws {
        // Given
        let tool = makeTool()
        let file = try XCTUnwrap(root).appending(path: "notes.md")
        try Data("old content that is longer".utf8).write(to: file)

        // When
        let result = try await tool.execute(arguments: arguments(filePath: "notes.md", content: "new"))

        // Then
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "new")
        XCTAssertEqual(result.text, "Wrote notes.md (3 bytes, 1 lines).")
    }

    func test_execute_parentIsFile_throwsAndLeavesItAlone() async throws {
        // Given
        let tool = makeTool()
        let file = try XCTUnwrap(root).appending(path: "file.txt")
        try Data("keep".utf8).write(to: file)

        // When / Then
        await assertThrows(WriteFileToolError.parentIsFile(path: "file.txt")) {
            _ = try await tool.execute(arguments: arguments(filePath: "file.txt/child.txt", content: "x"))
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "keep")
    }

    func test_execute_deepPathWithFileAncestor_throwsParentIsFileForNearestFileAncestor() async throws {
        // Given
        let tool = makeTool()
        let file = try XCTUnwrap(root).appending(path: "a")
        try Data("keep".utf8).write(to: file)

        // When / Then
        await assertThrows(WriteFileToolError.parentIsFile(path: "a")) {
            _ = try await tool.execute(arguments: arguments(filePath: "a/b/c.txt", content: "x"))
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "keep")
    }

    func test_execute_existingFile_keepsPermissionBitsAcrossAtomicWrite() async throws {
        // Given
        let tool = makeTool()
        let file = try XCTUnwrap(root).appending(path: "script.sh")
        try Data("old".utf8).write(to: file)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)

        // When
        _ = try await tool.execute(arguments: arguments(filePath: "script.sh", content: "new"))

        // Then
        XCTAssertEqual(try posixPermissions(of: file), 0o755)
    }

    func test_execute_newFile_getsDefaultPermissions() async throws {
        // Given
        let tool = makeTool()
        let control = try XCTUnwrap(root).appending(path: "control.txt")
        try Data("control".utf8).write(to: control)

        // When
        _ = try await tool.execute(arguments: arguments(filePath: "fresh.txt", content: "new"))

        // Then
        let fresh = try XCTUnwrap(root).appending(path: "fresh.txt")
        XCTAssertEqual(try posixPermissions(of: fresh), try posixPermissions(of: control))
    }

    func test_execute_multiLineContent_countsLinesWithoutTrailingNewline() async throws {
        // Given
        let tool = makeTool()

        // When
        let result = try await tool.execute(arguments: arguments(filePath: "a.txt", content: "one\ntwo\nthree"))

        // Then
        XCTAssertEqual(result.text, "Wrote a.txt (13 bytes, 3 lines).")
    }

    func test_execute_trailingNewline_addsNoEmptyLine() async throws {
        // Given
        let tool = makeTool()

        // When
        let result = try await tool.execute(arguments: arguments(filePath: "a.txt", content: "one\ntwo\n\n"))

        // Then
        XCTAssertEqual(result.text, "Wrote a.txt (9 bytes, 3 lines).")
    }

    func test_metadata_writeFile_isAskWithGuidance() {
        // Given / When
        let tool = BuiltInTool(rawValue: "write")

        // Then
        XCTAssertEqual(tool, .writeFile)
        XCTAssertEqual(tool?.defaultPermission, .ask)
        XCTAssertTrue(tool?.agentGuidance.hasPrefix("- `write`:") == true)
        XCTAssertTrue(tool?.isDesktopCodingTool == true)
    }

    // MARK: - Private

    private func makeTool() -> WriteFileTool {
        WriteFileTool(workspace: DesktopWorkspace(root: root), fileManager: fileManager)
    }

    private func arguments(filePath: String, content: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: ["file_path": filePath, "content": content])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private func contentsOfRoot() throws -> [String] {
        try fileManager.contentsOfDirectory(atPath: XCTUnwrap(root).path).sorted()
    }

    private func posixPermissions(of url: URL) throws -> Int {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        let permissions = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)
        return permissions.intValue
    }

    private func assertThrows(
        _ expected: WriteFileToolError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ action: () async throws -> Void
    ) async {
        do {
            try await action()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? WriteFileToolError, expected, file: file, line: line)
        }
    }

    private func assertThrowsOutsideWorkspace(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ action: () async throws -> Void
    ) async {
        do {
            try await action()
            XCTFail("Expected outsideWorkspace", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace, file: file, line: line)
        }
    }
}

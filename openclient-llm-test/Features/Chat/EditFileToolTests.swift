//
//  EditFileToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class EditFileToolTests: XCTestCase {
    private var root: URL!
    private var outside: URL!
    private var tool: EditFileTool!
    private let fileManager = FileManager.default

    override func setUp() async throws {
        let base = fileManager.temporaryDirectory.appending(path: "EditFileToolTests-" + UUID().uuidString)
        root = base.appending(path: "root", directoryHint: .isDirectory)
        outside = base.appending(path: "outside", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        tool = EditFileTool(workspace: DesktopWorkspace(root: try XCTUnwrap(root)))
    }

    override func tearDown() async throws {
        if let root {
            try? fileManager.removeItem(at: root.deletingLastPathComponent())
        }
    }

    // MARK: - Definition

    func test_definition_edit_isNamedEditWithStrictParameters() {
        // Given / When
        let function = tool.definition.function

        // Then
        XCTAssertEqual(function.name, "edit")
        XCTAssertEqual(Set(function.parameters.required), ["file_path", "old_string", "new_string"])
        XCTAssertEqual(function.parameters.properties["file_path"]?.type, "string")
        XCTAssertEqual(function.parameters.properties["old_string"]?.type, "string")
        XCTAssertEqual(function.parameters.properties["new_string"]?.type, "string")
        XCTAssertEqual(function.parameters.properties["replace_all"]?.type, "boolean")
        guard case .allowed(false)? = function.parameters.additionalProperties else {
            return XCTFail("edit must disallow additional properties")
        }
    }

    // MARK: - Argument validation

    func test_execute_unknownKey_throwsWithoutTouchingFile() async throws {
        // Given
        let url = try makeFile(contents: "let a = 1\n")

        // When
        try await assertThrows("JSON object") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"a.swift","old_string":"a","new_string":"b","extra":1}"#
            )
        }

        // Then
        XCTAssertEqual(try contents(of: url), "let a = 1\n")
    }

    func test_execute_wrongTypeOrNonObject_throwsInvalidArguments() async throws {
        // Given
        _ = try makeFile(contents: "let a = 1\n")
        let payloads = [
            "[\"file_path\"]",
            #"{"file_path":"a.swift","old_string":1,"new_string":"b"}"#,
            #"{"file_path":"a.swift","old_string":"a","new_string":"b","replace_all":"yes"}"#,
            #"{"file_path":"a.swift","old_string":"a"}"#
        ]

        // When / Then
        for payload in payloads {
            try await assertThrows("JSON object") {
                _ = try await self.tool.execute(arguments: payload)
            }
        }
    }

    func test_execute_blankPath_throwsWithoutTouchingFile() async throws {
        // Given
        _ = try makeFile(contents: "let a = 1\n")

        // When / Then
        try await assertThrows("file_path is empty") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"  ","old_string":"a","new_string":"b"}"#
            )
        }
    }

    func test_execute_emptyOldString_throwsWithoutTouchingFile() async throws {
        // Given
        let url = try makeFile(contents: "let a = 1\n")

        // When / Then
        try await assertThrows("old_string is empty") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"a.swift","old_string":"","new_string":"b"}"#
            )
        }
        XCTAssertEqual(try contents(of: url), "let a = 1\n")
    }

    func test_execute_identicalStrings_throwsWithoutTouchingFile() async throws {
        // Given
        let url = try makeFile(contents: "let a = 1\n")

        // When / Then
        try await assertThrows("identical") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"a.swift","old_string":"let a","new_string":"let a"}"#
            )
        }
        XCTAssertEqual(try contents(of: url), "let a = 1\n")
    }

    func test_execute_overLongStrings_throwsWithoutTouchingFile() async throws {
        // Given
        let url = try makeFile(contents: "let a = 1\n")
        let long = String(repeating: "x", count: EditFileTool.maxStringLength + 1)
        // When / Then
        try await assertThrows("at most 262144") {
            _ = try await self.tool.execute(arguments: try makeArguments(oldString: long, newString: "b"))
        }
        XCTAssertEqual(try contents(of: url), "let a = 1\n")
    }

    func test_execute_pathOutsideWorkspace_throwsOutsideWorkspace() async throws {
        // Given
        let url = try XCTUnwrap(outside).appending(path: "secret.txt")
        try Data("secret".utf8).write(to: url)

        // When
        try await assertThrows("outside the coding folder") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"../outside/secret.txt","old_string":"secret","new_string":"x"}"#
            )
        }

        // Then
        XCTAssertEqual(try contents(of: url), "secret")
    }

    func test_execute_missingFile_throwsFileNotFound() async throws {
        // Given / When / Then
        try await assertThrows("does not exist") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"missing.swift","old_string":"a","new_string":"b"}"#
            )
        }
    }

    func test_execute_directoryPath_throwsIsDirectory() async throws {
        // Given
        try fileManager.createDirectory(
            at: try XCTUnwrap(root).appending(path: "Sources"), withIntermediateDirectories: true
        )

        // When / Then
        try await assertThrows("folder") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"Sources","old_string":"a","new_string":"b"}"#
            )
        }
    }

    func test_execute_invalidUTF8File_isRefused() async throws {
        // Given
        let url = try XCTUnwrap(root).appending(path: "binary.dat")
        try Data([0xFF, 0xFE, 0x00, 0x61]).write(to: url)

        // When
        try await assertThrows("not UTF-8") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"binary.dat","old_string":"a","new_string":"b"}"#
            )
        }

        // Then
        XCTAssertEqual(try Data(contentsOf: url), Data([0xFF, 0xFE, 0x00, 0x61]))
    }

    func test_execute_fileOver25MB_isRefusedUnchanged() async throws {
        // Given
        let url = try XCTUnwrap(root).appending(path: "huge.log")
        try Data(count: EditFileTool.maxFileByteCount + 1).write(to: url)

        // When
        try await assertThrows("larger than 25 MB") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"huge.log","old_string":"a","new_string":"b"}"#
            )
        }

        // Then
        let size = try XCTUnwrap(fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)
        XCTAssertEqual(size.intValue, EditFileTool.maxFileByteCount + 1)
    }

    func test_execute_replaceAllWouldPass25MB_isRefusedUnchanged() async throws {
        // Given
        let replacement = String(repeating: "b", count: 200_000)
        let url = try makeFile(contents: String(repeating: "a\n", count: 200))
        let arguments = try XCTUnwrap(
            String(data: JSONSerialization.data(
                withJSONObject: ["file_path": url.lastPathComponent, "old_string": "a", "new_string": replacement, "replace_all": true]
            ), encoding: .utf8)
        )

        // When / Then
        try await assertThrows("would be larger than 25 MB") {
            _ = try await self.tool.execute(arguments: arguments)
        }
        XCTAssertEqual(try contents(of: url), String(repeating: "a\n", count: 200))
    }

    func test_execute_argumentsOverByteCap_areRefused() async throws {
        // Given
        _ = try makeFile(contents: "a")
        let arguments = try XCTUnwrap(
            String(data: JSONSerialization.data(
                withJSONObject: [
                    "file_path": "a.swift", "old_string": "a", "new_string": String(repeating: "\u{1F600}", count: 262_144)
                ]
            ), encoding: .utf8)
        )

        // When / Then
        try await assertThrows("arguments are larger than") {
            _ = try await self.tool.execute(arguments: arguments)
        }
    }

    func test_execute_emptyFile_throwsReadHint() async throws {
        // Given
        _ = try makeFile(contents: "")

        // When / Then
        try await assertThrows("`read` tool") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"a.swift","old_string":"a","new_string":"b"}"#
            )
        }
    }

    // MARK: - Replacement

    func test_execute_uniqueMatch_replacesItAndReportsOneReplacement() async throws {
        // Given
        let url = try makeFile("Sources/App.swift", contents: "struct App {\n    let title = \"Hello\"\n}\n")

        // When
        let result = try await tool.execute(
            arguments: try makeArguments(
                filePath: "Sources/App.swift",
                oldString: "    let title = \"Hello\"",
                newString: "    let title = \"Goodbye\""
            )
        )

        // Then
        XCTAssertEqual(try contents(of: url), "struct App {\n    let title = \"Goodbye\"\n}\n")
        XCTAssertEqual(result.text, "Edited Sources/App.swift: 1 replacement.")
    }

    func test_execute_noMatch_throwsReadHintAndKeepsFile() async throws {
        // Given
        let url = try makeFile(contents: "let a = 1\n")

        // When
        try await assertThrows("`read` tool") {
            _ = try await self.tool.execute(
                arguments: #"{"file_path":"a.swift","old_string":"let b","new_string":"let c"}"#
            )
        }

        // Then
        XCTAssertEqual(try contents(of: url), "let a = 1\n")
    }

    func test_execute_twoMatchesWithoutReplaceAll_throwsAndKeepsFile() async throws {
        // Given
        let url = try makeFile(contents: "count += 1\ncount += 1\n")

        // When
        try await assertThrows("2 times") {
            _ = try await self.tool.execute(
                arguments: try makeArguments(oldString: "count += 1", newString: "count += 2")
            )
        }

        // Then
        XCTAssertEqual(try contents(of: url), "count += 1\ncount += 1\n")
    }

    func test_execute_twoMatchesWithReplaceAll_replacesBothAndReportsTwo() async throws {
        // Given
        let url = try makeFile(contents: "count += 1\ncount += 1\n")

        // When
        let result = try await tool.execute(
            arguments: try makeArguments(oldString: "count += 1", newString: "count += 2", replaceAll: true)
        )

        // Then
        XCTAssertEqual(try contents(of: url), "count += 2\ncount += 2\n")
        XCTAssertEqual(result.text, "Edited a.swift: 2 replacements.")
    }

    func test_execute_literalBrackets_matchesWithoutRegex() async throws {
        // Given
        let url = try makeFile(contents: "items[0]\n")

        // When
        let result = try await tool.execute(
            arguments: try makeArguments(oldString: "s[0]", newString: "s[1]")
        )

        // Then
        XCTAssertEqual(try contents(of: url), "items[1]\n")
        XCTAssertTrue(result.text.hasSuffix(": 1 replacement."))
    }

    // MARK: - Line endings

    func test_execute_crlfFileWithLFOldString_replacesAndKeepsCRLEverywhere() async throws {
        // Given
        let url = try makeFile(contents: "line one\r\nline two\r\nline three\r\n")

        // When
        let result = try await tool.execute(
            arguments: try makeArguments(
                oldString: "line one\nline two",
                newString: "first\nsecond"
            )
        )

        // Then
        XCTAssertEqual(try contents(of: url), "first\r\nsecond\r\nline three\r\n")
        XCTAssertEqual(result.text, "Edited a.swift: 1 replacement.")
    }

    func test_execute_crlfFileWithReplaceAll_replacesEveryOccurrenceKeepingCRLF() async throws {
        // Given
        let url = try makeFile(contents: "count += 1\r\ncount += 1\r\n")

        // When
        let result = try await tool.execute(
            arguments: try makeArguments(oldString: "count += 1", newString: "count += 2", replaceAll: true)
        )

        // Then
        XCTAssertEqual(try contents(of: url), "count += 2\r\ncount += 2\r\n")
        XCTAssertEqual(result.text, "Edited a.swift: 2 replacements.")
    }

    func test_execute_crlfFileWithCRLFStrings_matchesWithoutDoubleConversion() async throws {
        // Given
        let url = try makeFile(contents: "keep\r\nswap\r\n")

        // When
        _ = try await tool.execute(
            arguments: try makeArguments(oldString: "keep\r\nswap", newString: "swap\r\nkeep")
        )

        // Then
        XCTAssertEqual(try contents(of: url), "swap\r\nkeep\r\n")
    }

    func test_execute_lfFileWithCRLFStrings_convertsStringsToLF() async throws {
        // Given
        let url = try makeFile(contents: "let a = 1\nlet b = 2\n")

        // When
        _ = try await tool.execute(
            arguments: try makeArguments(oldString: "let a = 1\r\nlet b = 2", newString: "let a = 10\r\nlet b = 20")
        )

        // Then
        XCTAssertEqual(try contents(of: url), "let a = 10\nlet b = 20\n")
    }

    // MARK: - Permissions

    func test_execute_existingFile_keepsPermissionBitsAcrossAtomicWrite() async throws {
        // Given
        let url = try makeFile(contents: "let a = 1\n")
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)

        // When
        _ = try await tool.execute(
            arguments: try makeArguments(oldString: "let a = 1", newString: "let a = 2")
        )

        // Then
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.posixPermissions] as? NSNumber, 0o755)
        XCTAssertEqual(try contents(of: url), "let a = 2\n")
    }

    // MARK: - BuiltInTool metadata

    func test_builtInTool_editRawValue_mapsToEditFileAndAsks() {
        // Given / When / Then
        XCTAssertEqual(BuiltInTool(rawValue: "edit"), .editFile)
        XCTAssertEqual(BuiltInTool.editFile.defaultPermission, .ask)
        XCTAssertEqual(BuiltInTool.editFile.symbolName, "pencil.and.list.clipboard")
    }

    func test_agentGuidance_editFile_namesTheTool() {
        // Given / When
        let guidance = BuiltInTool.editFile.agentGuidance

        // Then
        XCTAssertTrue(guidance.hasPrefix("- `edit`:"))
        XCTAssertTrue(guidance.contains("edit"))
        XCTAssertTrue(guidance.contains("replace_all"))
        XCTAssertTrue(guidance.hasSuffix("\n"))
    }

    // MARK: - Private

    /// Writes `contents` to a file in the workspace root, creating parent folders when needed.
    private func makeFile(_ name: String = "a.swift", contents: String) throws -> URL {
        let url = try XCTUnwrap(root).appending(path: name)
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func makeArguments(
        filePath: String = "a.swift", oldString: String, newString: String, replaceAll: Bool? = nil
    ) throws -> String {
        var object: [String: Any] = ["file_path": filePath, "old_string": oldString, "new_string": newString]
        if let replaceAll { object["replace_all"] = replaceAll }
        let data = try JSONSerialization.data(withJSONObject: object)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    private func contents(of url: URL) throws -> String {
        try XCTUnwrap(String(data: Data(contentsOf: url), encoding: .utf8))
    }

    private func assertThrows(
        _ expectedFragment: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ action: () async throws -> Void
    ) async throws {
        do {
            try await action()
            XCTFail("Expected an error mentioning \(expectedFragment)", file: file, line: line)
        } catch {
            XCTAssertTrue(
                (error as? LocalizedError)?.errorDescription?.contains(expectedFragment) == true,
                "Expected an error mentioning \(expectedFragment), got: \(error)",
                file: file,
                line: line
            )
        }
    }
}

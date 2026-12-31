//
//  DesktopWorkspaceInstructionsTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class DesktopWorkspaceInstructionsTests: XCTestCase {
    private var root: URL!
    private var outside: URL!
    private let fileManager = FileManager.default
    private let note = DesktopWorkspaceInstructions.truncationNote(for: "AGENTS.md")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = fileManager.temporaryDirectory.appending(path: "DesktopWorkspaceInstructionsTests-" + UUID().uuidString)
        root = base.appending(path: "root", directoryHint: .isDirectory)
        outside = base.appending(path: "outside", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? fileManager.removeItem(at: root.deletingLastPathComponent())
        }
        try super.tearDownWithError()
    }

    func test_load_folderWithoutFile_isAbsent() throws {
        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.content, .absent)
        XCTAssertNil(instructions.text)
        XCTAssertEqual(instructions.workspacePath, try XCTUnwrap(root).resolvingSymlinksInPath().standardizedFileURL.path)
    }

    func test_load_readsTheFileAndNamesTheFolder() throws {
        // Given
        try "# Rules\n\nRun the tests.\n".write(
            to: try XCTUnwrap(root).appending(path: "AGENTS.md"), atomically: true, encoding: .utf8
        )

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.content, .text("# Rules\n\nRun the tests.\n", truncated: false))
    }

    func test_load_emptyFile_isAbsent() throws {
        // Given
        try " \n".write(to: try XCTUnwrap(root).appending(path: "AGENTS.md"), atomically: true, encoding: .utf8)

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.content, .absent)
    }

    func test_load_onlyClaudeFile_usesIt() throws {
        // Given
        try write("Claude rules\n", to: "CLAUDE.md")

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.fileName, "CLAUDE.md")
        XCTAssertEqual(instructions.text, "Claude rules\n")
    }

    func test_load_emptyAgentsFile_fallsBackToClaudeFile() throws {
        // Given
        try write("\n", to: "AGENTS.md")
        try write("Claude rules\n", to: "CLAUDE.md")

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.fileName, "CLAUDE.md")
        XCTAssertEqual(instructions.text, "Claude rules\n")
    }

    func test_load_bothFiles_usesOnlyAgentsFile() throws {
        // Given
        try write("Agent rules\n", to: "AGENTS.md")
        try write("Claude rules\n", to: "CLAUDE.md")

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.fileName, "AGENTS.md")
        XCTAssertEqual(instructions.text, "Agent rules\n")
    }

    func test_load_claudeSymlinkLeadingOutsideTheFolder_isUnreadable() throws {
        // Given
        try "Secrets\n".write(to: try XCTUnwrap(outside).appending(path: "notes"), atomically: true, encoding: .utf8)
        try fileManager.createSymbolicLink(
            at: try XCTUnwrap(root).appending(path: "CLAUDE.md"),
            withDestinationURL: try XCTUnwrap(outside).appending(path: "notes")
        )

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.fileName, "CLAUDE.md")
        XCTAssertEqual(instructions.content, .unreadable)
    }

    func test_load_symlinkLeadingOutsideTheFolder_isUnreadable() throws {
        // Given
        try "Secrets\n".write(to: try XCTUnwrap(outside).appending(path: "AGENTS.md"), atomically: true, encoding: .utf8)
        try fileManager.createSymbolicLink(
            at: try XCTUnwrap(root).appending(path: "AGENTS.md"),
            withDestinationURL: try XCTUnwrap(outside).appending(path: "AGENTS.md")
        )

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.content, .unreadable)
    }

    func test_load_folderNamedLikeTheFile_isUnreadable() throws {
        // Given
        try fileManager.createDirectory(at: try XCTUnwrap(root).appending(path: "AGENTS.md"), withIntermediateDirectories: true)

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.content, .unreadable)
    }

    func test_load_binaryFile_isUnreadable() throws {
        // Given
        try Data([0x50, 0x4B, 0x00, 0x01]).write(to: try XCTUnwrap(root).appending(path: "AGENTS.md"))

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.content, .unreadable)
    }

    func test_load_fileOverTheSizeLimit_isUnreadable() throws {
        // Given
        try Data(repeating: 0x61, count: 1_048_577).write(to: try XCTUnwrap(root).appending(path: "AGENTS.md"))

        // When
        let instructions = DesktopWorkspaceInstructions.load(from: DesktopWorkspace(root: try XCTUnwrap(root)))

        // Then
        XCTAssertEqual(instructions.content, .unreadable)
    }

    func test_text_longFile_isCutAtTheCharacterCapWithANote() {
        // Given
        let text = String(repeating: "a", count: DesktopWorkspaceInstructions.maxCharacters + 500)

        // When
        let content = DesktopWorkspaceInstructions.text(from: Data(text.utf8), fileName: "AGENTS.md")

        // Then
        guard case .text(let kept, let truncated) = content else { return XCTFail("Expected text") }
        XCTAssertTrue(truncated)
        XCTAssertTrue(kept.hasSuffix(note))
        XCTAssertEqual(kept.count, DesktopWorkspaceInstructions.maxCharacters + 2 + note.count)
    }

    func test_text_byteCapFallsInsideAMultibyteCharacter_keepsWholeCharacters() {
        // Given — four-byte characters, so the byte cap splits one
        let text = String(repeating: "🎉", count: DesktopWorkspaceInstructions.maxCharacters + 100)

        // When
        let content = DesktopWorkspaceInstructions.text(from: Data(text.utf8), fileName: "AGENTS.md")

        // Then
        guard case .text(let kept, let truncated) = content else { return XCTFail("Expected text") }
        XCTAssertTrue(truncated)
        XCTAssertEqual(kept.count, DesktopWorkspaceInstructions.maxCharacters + 2 + note.count)
        XCTAssertTrue(kept.hasPrefix(String(repeating: "🎉", count: DesktopWorkspaceInstructions.maxCharacters)))
    }

    func test_text_byteCapSplittingAMultibyteCharacter_dropsOnlyThatCharacter() {
        // Given — the byte cap lands two bytes into the last character
        let text = String(repeating: "a", count: DesktopWorkspaceInstructions.maxCharacters * 4 - 2) + "🎉"

        // When
        let content = DesktopWorkspaceInstructions.text(from: Data(text.utf8), fileName: "AGENTS.md")

        // Then
        guard case .text(let kept, let truncated) = content else { return XCTFail("Expected text") }
        XCTAssertTrue(truncated)
        XCTAssertEqual(
            kept, String(repeating: "a", count: DesktopWorkspaceInstructions.maxCharacters) + "\n\n"
                + note
        )
    }

    func test_text_shortText_isKeptWhole() {
        // When
        let content = DesktopWorkspaceInstructions.text(from: Data("Hi".utf8), fileName: "AGENTS.md")

        // Then
        XCTAssertEqual(content, .text("Hi", truncated: false))
    }

    private func write(_ text: String, to fileName: String) throws {
        try text.write(to: try XCTUnwrap(root).appending(path: fileName), atomically: true, encoding: .utf8)
    }
}

//
//  LocalSkillStoreTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class LocalSkillStoreTests: XCTestCase {
    // MARK: - Front matter

    func test_parseFrontMatter_quotedValues_extractsNameAndDescription() {
        // Given
        let text = """
            ---
            name: "PDF Toolkit"
            description: 'Extracts text from PDF files.'
            ---

            # PDF Toolkit
            """

        // When
        let values = SkillFrontMatter.parse(text)

        // Then
        XCTAssertEqual(values.name, "PDF Toolkit")
        XCTAssertEqual(values.description, "Extracts text from PDF files.")
    }

    func test_parseFrontMatter_unquotedValues_extractsNameAndDescription() {
        // Given
        let text = """
            ---
            name: pdf-toolkit
            description: Extracts text from PDF files
            ---
            """

        // When
        let values = SkillFrontMatter.parse(text)

        // Then
        XCTAssertEqual(values.name, "pdf-toolkit")
        XCTAssertEqual(values.description, "Extracts text from PDF files")
    }

    func test_parseFrontMatter_foldedDescription_joinsContinuationLines() {
        // Given
        let text = """
            ---
            name: pdf-toolkit
            description: >
              Extracts text from PDF files,
              including scanned documents.
            ---
            """

        // When
        let values = SkillFrontMatter.parse(text)

        // Then
        XCTAssertEqual(values.name, "pdf-toolkit")
        XCTAssertEqual(values.description, "Extracts text from PDF files, including scanned documents.")
    }

    func test_parseFrontMatter_literalDescription_keepsLineBreaks() {
        // Given
        let text = """
            ---
            name: pdf-toolkit
            description: |
              First line.
              Second line.
            ---
            """

        // When
        let values = SkillFrontMatter.parse(text)

        // Then
        XCTAssertEqual(values.description, "First line.\nSecond line.")
    }

    func test_parseFrontMatter_missingBlock_returnsNilValues() {
        // Given
        let text = "# Just a heading\n\nBody line."

        // When
        let values = SkillFrontMatter.parse(text)

        // Then
        XCTAssertNil(values.name)
        XCTAssertNil(values.description)
    }

    // MARK: - Discovery

    func test_discover_threeRoots_findsSkillInEachRoot() throws {
        // Given
        let home = try makeTemporaryDirectory()
        let workspace = try makeTemporaryDirectory()
        try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        try writeSkill(named: "beta", in: home.appending(path: ".claude/skills"))
        try writeSkill(named: "gamma", in: workspace.appending(path: ".agents/skills"))

        // When
        let skills = LocalSkillStore(homeDirectory: home, workspaceDirectory: workspace).discover()

        // Then
        XCTAssertEqual(skills.map(\.info.id), ["alpha", "beta", "gamma"])
    }

    func test_discover_withoutWorkspace_readsNoHomeSkills() throws {
        // Given
        let home = try makeTemporaryDirectory()
        try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        try writeSkill(named: "beta", in: home.appending(path: ".claude/skills"))

        // When
        let sut = LocalSkillStore(homeDirectory: home)

        // Then
        XCTAssertTrue(sut.roots.isEmpty)
        XCTAssertTrue(sut.discover().isEmpty)
    }

    func test_discover_duplicateFolderNameEarlierRootWins() throws {
        // Given
        let home = try makeTemporaryDirectory()
        let workspace = try makeTemporaryDirectory()
        try writeSkill(
            named: "shared", in: home.appending(path: ".agents/skills"),
            skillMD: "---\nname: shared\ndescription: from home\n---\n"
        )
        try writeSkill(
            named: "shared", in: workspace.appending(path: ".agents/skills"),
            skillMD: "---\nname: shared\ndescription: from workspace\n---\n"
        )

        // When
        let skills = LocalSkillStore(homeDirectory: home, workspaceDirectory: workspace).discover()

        // Then
        XCTAssertEqual(skills.map(\.info.id), ["shared"])
        XCTAssertEqual(skills.first?.info.description, "from home")
    }

    func test_discover_missingRootsAndFoldersWithoutSkillMd_yieldNothing() throws {
        // Given
        let home = try makeTemporaryDirectory()
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: home.appending(path: ".agents/skills/empty-folder", directoryHint: .isDirectory),
            withIntermediateDirectories: true
        )

        // When
        let skills = LocalSkillStore(
            homeDirectory: home, workspaceDirectory: home.appending(path: "project")
        ).discover()

        // Then
        XCTAssertTrue(skills.isEmpty)
    }

    func test_discover_missingFrontMatter_fallsBackToFolderNameAndFirstBodyLine() throws {
        // Given
        let home = try makeTemporaryDirectory()
        try writeSkill(
            named: "fallback-skill", in: home.appending(path: ".agents/skills"),
            skillMD: "# Title\n\nFirst body line.\nSecond line.\n"
        )

        // When
        let skills = LocalSkillStore(
            homeDirectory: home, workspaceDirectory: home.appending(path: "project")
        ).discover()

        // Then
        XCTAssertEqual(skills.first?.info.id, "fallback-skill")
        XCTAssertNil(skills.first?.info.displayTitle)
        XCTAssertEqual(skills.first?.info.description, "First body line.")
    }

    func test_discover_mapsFrontMatterIntoSkillInfoFields() throws {
        // Given
        let home = try makeTemporaryDirectory()
        try writeSkill(
            named: "alpha-folder", in: home.appending(path: ".agents/skills"),
            skillMD: "---\nname: Alpha\ndescription: Does alpha things\n---\nBody.\n"
        )

        // When
        let skills = LocalSkillStore(
            homeDirectory: home, workspaceDirectory: home.appending(path: "project")
        ).discover()

        // Then
        let info = try XCTUnwrap(skills.first?.info)
        XCTAssertEqual(info.id, "alpha-folder")
        XCTAssertEqual(info.displayTitle, "Alpha")
        XCTAssertEqual(info.description, "Does alpha things")
        XCTAssertEqual(info.source, "local")
    }

    func test_discover_workspaceSkillLinkedOutsideTheWorkspace_isIgnored() throws {
        // Given
        let home = try makeTemporaryDirectory()
        let workspace = try makeTemporaryDirectory()
        let outside = try makeTemporaryDirectory()
        try writeSkill(named: "private", in: outside)
        try writeSkill(named: "inside", in: workspace.appending(path: "tools"))
        let root = workspace.appending(path: ".agents/skills", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "escape"), withDestinationURL: outside.appending(path: "private")
        )
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "linked"), withDestinationURL: workspace.appending(path: "tools/inside")
        )

        // When
        let skills = LocalSkillStore(homeDirectory: home, workspaceDirectory: workspace).discover()

        // Then
        XCTAssertEqual(skills.map(\.info.id), ["linked"])
    }

    func test_discover_homeSkillLinkedElsewhere_isFound() throws {
        // Given
        let home = try makeTemporaryDirectory()
        let checkout = try makeTemporaryDirectory()
        try writeSkill(named: "shared", in: checkout)
        let root = home.appending(path: ".claude/skills", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "shared"), withDestinationURL: checkout.appending(path: "shared")
        )

        // When
        let skills = LocalSkillStore(
            homeDirectory: home, workspaceDirectory: home.appending(path: "project")
        ).discover()

        // Then
        XCTAssertEqual(skills.map(\.info.id), ["shared"])
    }

    func test_discover_skillMdLinkedOutsideOrTooLarge_isIgnored() throws {
        // Given
        let home = try makeTemporaryDirectory()
        let root = home.appending(path: ".agents/skills", directoryHint: .isDirectory)
        let secret = home.appending(path: "secret.txt")
        try "top secret".write(to: secret, atomically: true, encoding: .utf8)
        let folder = root.appending(path: "leak", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "SKILL.md"), withDestinationURL: secret
        )
        try writeSkill(
            named: "huge", in: root, skillMD: String(repeating: "x", count: SkillFileReader.maximumTextByteCount + 1)
        )

        // When
        let skills = LocalSkillStore(
            homeDirectory: home, workspaceDirectory: home.appending(path: "project")
        ).discover()

        // Then
        XCTAssertTrue(skills.isEmpty)
    }

    // MARK: - Helpers

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "jackfield-local-skills-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func writeSkill(
        named name: String, in root: URL, skillMD: String = "---\nname: alpha\n---\nBody.\n"
    ) throws {
        let folder = root.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try skillMD.write(to: folder.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
    }
}

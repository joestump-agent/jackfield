//
//  SkillArchiveTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SkillArchiveTests: XCTestCase {
    private let skillEntries: [(path: String, contents: String)] = [
        ("SKILL.md", "# PDF Summarizer"),
        ("scripts/run.py", "print('run')"),
        ("references/guide.md", "Guide")
    ]

    func test_wrappedInFolder_manifestAtRoot_movesEveryEntryIntoTheFolder() throws {
        // Given: the layout LiteLLM's Skill Hub serves.
        let archive = SkillArchiveFixture.make(skillEntries)

        // When
        let wrapped = try SkillArchive.wrappedInFolder(archive, named: "pdf-summarizer")

        // Then
        XCTAssertEqual(try SkillArchive.entryPaths(in: wrapped), [
            "pdf-summarizer/SKILL.md",
            "pdf-summarizer/scripts/run.py",
            "pdf-summarizer/references/guide.md"
        ])
        XCTAssertEqual(SkillArchiveFixture.contentsByPath(in: wrapped), [
            "pdf-summarizer/SKILL.md": "# PDF Summarizer",
            "pdf-summarizer/scripts/run.py": "print('run')",
            "pdf-summarizer/references/guide.md": "Guide"
        ])
    }

    func test_wrappedInFolder_streamedArchive_writesSizesIntoLocalHeaders() throws {
        // Given: a streamed archive keeps sizes after each entry, not in its local header.
        let archive = SkillArchiveFixture.make(skillEntries, usesDataDescriptors: true)

        // When
        let wrapped = try SkillArchive.wrappedInFolder(archive, named: "pdf-summarizer")

        // Then
        XCTAssertEqual(
            SkillArchiveFixture.contentsByPath(in: wrapped)["pdf-summarizer/scripts/run.py"],
            "print('run')"
        )
        XCTAssertEqual(try SkillArchive.entryPaths(in: wrapped).count, 3)
    }

    func test_wrappedInFolder_alreadyInOneFolder_returnsTheArchiveUnchanged() throws {
        // Given
        let archive = SkillArchiveFixture.make([
            ("my-skill/SKILL.md", "# My Skill"),
            ("my-skill/scripts/run.py", "print('run')")
        ])

        // When
        let wrapped = try SkillArchive.wrappedInFolder(archive, named: "other-name")

        // Then
        XCTAssertEqual(wrapped, archive)
    }

    func test_wrappedInFolder_severalSkillFolders_throwsMissingManifest() {
        // Given: a repository archive with two skills and no SKILL.md at its root.
        let archive = SkillArchiveFixture.make([
            ("skills/first/SKILL.md", "# First"),
            ("skills/second/SKILL.md", "# Second")
        ])

        // When / Then
        XCTAssertThrowsError(try SkillArchive.wrappedInFolder(archive, named: "skills")) { error in
            XCTAssertEqual(error as? SkillArchive.ArchiveError, .missingManifest)
        }
    }

    func test_wrappedInFolder_entryLeavingTheArchive_throwsUnreadable() {
        // Given
        let archive = SkillArchiveFixture.make([
            ("SKILL.md", "# Skill"),
            ("../outside.txt", "outside")
        ])

        // When / Then
        XCTAssertThrowsError(try SkillArchive.wrappedInFolder(archive, named: "skill")) { error in
            XCTAssertEqual(error as? SkillArchive.ArchiveError, .unreadable)
        }
    }

    func test_wrappedInFolder_notAnArchive_throwsUnreadable() {
        // Given
        let archive = Data("not a zip archive, only some text that is long enough".utf8)

        // When / Then
        XCTAssertThrowsError(try SkillArchive.wrappedInFolder(archive, named: "skill")) { error in
            XCTAssertEqual(error as? SkillArchive.ArchiveError, .unreadable)
        }
    }

    func test_safeFolderName_unsafeCharacters_keepsOnlyLettersDigitsHyphensAndUnderscores() {
        XCTAssertEqual(SkillArchive.safeFolderName("pdf-summarizer_2"), "pdf-summarizer_2")
        XCTAssertEqual(SkillArchive.safeFolderName("../My Skill"), "My-Skill")
        XCTAssertEqual(SkillArchive.safeFolderName("///"), "skill")
    }
}

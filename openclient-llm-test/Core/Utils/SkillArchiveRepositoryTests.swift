//
//  SkillArchiveRepositoryTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SkillArchiveRepositoryTests: XCTestCase {
    /// The layout GitHub serves: the whole tree inside one folder named after the repository and commit.
    private let repositoryEntries: [(path: String, contents: String)] = [
        ("owner-skills-1a2b3c/", ""),
        ("owner-skills-1a2b3c/README.md", "# Skills"),
        ("owner-skills-1a2b3c/skills/pdf/SKILL.md", """
            ---
            name: pdf
            description: Reads and writes PDF files.
            ---
            # PDF
            """),
        ("owner-skills-1a2b3c/skills/pdf/scripts/merge.py", "print('merge')"),
        ("owner-skills-1a2b3c/skills/xlsx/SKILL.md", """
            ---
            name: "xlsx"
            description: |-
              Builds spreadsheets
              with formulas.
            ---
            """),
        ("owner-skills-1a2b3c/__MACOSX/skills/._SKILL.md", "metadata")
    ]

    func test_repositorySkills_hostWrappedArchive_listsEachSkillFolderWithItsManifest() throws {
        // Given
        let archive = SkillArchiveFixture.make(repositoryEntries, deflates: true)

        // When
        let skills = try SkillArchive.repositorySkills(in: archive)

        // Then
        XCTAssertEqual(skills.map(\.path), ["skills/pdf", "skills/xlsx"])
        XCTAssertEqual(skills.map(\.manifest), [
            SkillManifest(name: "pdf", description: "Reads and writes PDF files."),
            SkillManifest(name: "xlsx", description: "Builds spreadsheets\nwith formulas.")
        ])
        XCTAssertEqual(skills.map(\.fileCount), [2, 1])
        XCTAssertTrue(skills.allSatisfy(\.fitsSkillHub))
    }

    func test_repositorySkills_manifestAtRepositoryRoot_reportsTheRootAsAnEmptyPath() throws {
        // Given: an archive whose files are not wrapped in one folder.
        let archive = SkillArchiveFixture.make([
            ("SKILL.md", "---\nname: root-skill\ndescription: At the root.\n---\n"),
            ("scripts/run.py", "print('run')")
        ])

        // When
        let skills = try SkillArchive.repositorySkills(in: archive)

        // Then
        XCTAssertEqual(skills.map(\.path), [""])
        XCTAssertEqual(skills.first?.fileCount, 2)
        XCTAssertEqual(skills.first?.displayName, "root-skill")
    }

    func test_repositorySkills_archiveWithoutManifests_returnsNoSkills() throws {
        // Given
        let archive = SkillArchiveFixture.make([("repo-main/README.md", "# Nothing here")])

        // When
        let skills = try SkillArchive.repositorySkills(in: archive)

        // Then
        XCTAssertEqual(skills, [])
    }

    func test_repositorySkills_notAnArchive_throwsUnreadable() {
        XCTAssertThrowsError(try SkillArchive.repositorySkills(in: Data("not a zip".utf8))) { error in
            XCTAssertEqual(error as? SkillArchive.ArchiveError, .unreadable)
        }
    }

    func test_skillArchive_skillFolder_putsItsFilesAtTheArchiveRoot() throws {
        // Given
        let archive = SkillArchiveFixture.make(repositoryEntries)

        // When
        let upload = try SkillArchive.skillArchive(fromRepositoryArchive: archive, path: "skills/pdf")

        // Then: the layout a Skill Hub upload reads, without the sibling skill or the repository's README.
        XCTAssertEqual(try SkillArchive.entryPaths(in: upload), ["SKILL.md", "scripts/merge.py"])
        XCTAssertEqual(SkillArchiveFixture.contentsByPath(in: upload)["scripts/merge.py"], "print('merge')")
    }

    func test_skillArchive_compressedEntries_copiesThemWithoutInflating() throws {
        // Given
        let archive = SkillArchiveFixture.make(repositoryEntries, deflates: true)

        // When
        let upload = try SkillArchive.skillArchive(fromRepositoryArchive: archive, path: "skills/xlsx")

        // Then: the one compressed entry is still in place, and the archive lists only it.
        XCTAssertEqual(try SkillArchive.entryPaths(in: upload), ["SKILL.md"])
        XCTAssertEqual(try SkillArchive.repositorySkills(in: upload).first?.manifest.name, "xlsx")
    }

    func test_skillArchive_folderWithoutManifest_throwsMissingManifest() {
        // Given
        let archive = SkillArchiveFixture.make(repositoryEntries)

        // When / Then
        XCTAssertThrowsError(try SkillArchive.skillArchive(fromRepositoryArchive: archive, path: "skills")) { error in
            XCTAssertEqual(error as? SkillArchive.ArchiveError, .missingManifest)
        }
    }
}

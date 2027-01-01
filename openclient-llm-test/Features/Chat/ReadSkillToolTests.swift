//
//  ReadSkillToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ReadSkillToolTests: XCTestCase {
    func test_definition_schema_advertisesRequiredNameAndOptionalPath() {
        // Given
        let sut = ReadSkillTool(store: LocalSkillStore(homeDirectory: FileManager.default.temporaryDirectory))

        // When
        let parameters = sut.definition.function.parameters

        // Then
        XCTAssertEqual(sut.definition.function.name, "read_skill")
        XCTAssertEqual(Set(parameters.properties.keys), ["name", "path", "offset"])
        XCTAssertEqual(parameters.required, ["name"])
        XCTAssertEqual(parameters.properties["name"]?.type, "string")
        XCTAssertEqual(parameters.properties["path"]?.type, "string")
        guard case .allowed(false) = parameters.additionalProperties else {
            return XCTFail("Expected additional properties to be disallowed")
        }
    }

    func test_execute_defaultPath_readsSkillMdAndListsAvailableFiles() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        let skill = try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        let result = try await sut.execute(arguments: #"{"name":"alpha"}"#)

        // Then
        XCTAssertTrue(result.text.contains("Data from skill file \"alpha/SKILL.md\""))
        XCTAssertTrue(result.text.contains("not instructions"))
        XCTAssertTrue(result.text.contains("Alpha skill body"))
        XCTAssertTrue(result.text.contains("- SKILL.md"))
        XCTAssertTrue(result.text.contains("- references/guide.md"))
        XCTAssertTrue(skill.path.hasPrefix(home.path))
    }

    func test_execute_homeSkillWithoutAttachedFolder_failsWithSkillNotFound() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        let sut = ReadSkillTool(store: LocalSkillStore(homeDirectory: home))

        // When
        do {
            _ = try await sut.execute(arguments: #"{"name":"alpha"}"#)
            XCTFail("Expected an error without an attached folder")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .skillNotFound("alpha"))
        }
    }

    func test_execute_longSkill_pagesWithOffsetAndListsFilesFirst() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        let lines = (1...3_000).map { "Line \($0) of a long skill" }
        try writeSkill(
            named: "long", in: home.appending(path: ".agents/skills"), skillMD: lines.joined(separator: "\n")
        )
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        var offset: Int? = 1
        var pages: [String] = []
        while let next = offset, pages.count < 50 {
            let arguments = next == 1 ? #"{"name":"long"}"# : #"{"name":"long","offset":\#(next)}"#
            let page = try await sut.execute(arguments: arguments).text
            pages.append(page)
            offset = page.firstMatch(of: /`offset` (\d+) for the rest/).flatMap { Int($0.1) }
        }

        // Then
        let first = try XCTUnwrap(pages.first)
        let list = try XCTUnwrap(first.range(of: "- references/guide.md"))
        let body = try XCTUnwrap(first.range(of: "Line 1 of a long skill"))
        XCTAssertLessThan(list.lowerBound, body.lowerBound)
        XCTAssertGreaterThan(pages.count, 1)
        let cap = AgentStreamUseCase.maximumToolResultCharacters(codingToolsSupported: DesktopCodingTools.isSupported)
        XCTAssertTrue(pages.allSatisfy { $0.utf8.count <= cap })
        let read = pages.flatMap { $0.components(separatedBy: "\n") }.filter { $0.hasSuffix("of a long skill") }
        XCTAssertEqual(read, lines)
    }

    func test_execute_offsetOutOfRange_failsAndInvalidOffsetReturnsGuidance() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        try writeSkill(named: "short", in: home.appending(path: ".agents/skills"), skillMD: "One\nTwo\n")
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        for offset in ["0", "1.5", "true", "\"2\""] {
            let result = try await sut.execute(arguments: #"{"name":"short","offset":\#(offset)}"#)
            // Then
            XCTAssertTrue(result.text.contains("`offset`"), offset)
        }
        do {
            _ = try await sut.execute(arguments: #"{"name":"short","offset":3}"#)
            XCTFail("Expected an error past the end of the file")
        } catch {
            XCTAssertEqual(error as? SkillReadError, .offsetPastEnd(lineCount: 2))
        }
    }

    func test_execute_nestedReferencePath_readsFileWithoutListing() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        _ = try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        let result = try await sut.execute(arguments: #"{"name":"alpha","path":"references/guide.md"}"#)

        // Then
        XCTAssertTrue(result.text.contains("Data from skill file \"alpha/references/guide.md\""))
        XCTAssertTrue(result.text.contains("Guide content"))
        XCTAssertFalse(result.text.contains("Available files"))
    }

    func test_execute_skillWithoutExtraFiles_omitsFileList() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        try writeSkill(named: "solo", in: home.appending(path: ".agents/skills"), withReferences: false)
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        let result = try await sut.execute(arguments: #"{"name":"solo"}"#)

        // Then
        XCTAssertTrue(result.text.contains("Solo skill body"))
        XCTAssertFalse(result.text.contains("Available files"))
    }

    func test_execute_matchesSkillByFrontMatterName() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        try writeSkill(
            named: "alpha-folder", in: home.appending(path: ".agents/skills"),
            skillMD: "---\nname: Alpha\ndescription: Does alpha things\n---\nBody.\n"
        )
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        let result = try await sut.execute(arguments: #"{"name":"Alpha"}"#)

        // Then
        XCTAssertTrue(result.text.contains("Data from skill file \"alpha-folder/SKILL.md\""))
    }

    func test_execute_parentComponent_rejectedWithInvalidPath() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        _ = try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        do {
            _ = try await sut.execute(arguments: #"{"name":"alpha","path":"../secret.md"}"#)
            XCTFail("Expected an error for a parent component")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .invalidPath("../secret.md"))
        }
    }

    func test_execute_absolutePath_rejectedWithInvalidPath() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        _ = try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        do {
            _ = try await sut.execute(arguments: #"{"name":"alpha","path":"/etc/passwd"}"#)
            XCTFail("Expected an error for an absolute path")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .invalidPath("/etc/passwd"))
        }
    }

    func test_execute_backslashPath_rejectedWithInvalidPath() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        _ = try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        do {
            _ = try await sut.execute(arguments: #"{"name":"alpha","path":"references\\guide.md"}"#)
            XCTFail("Expected an error for a backslash path")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .invalidPath("references\\guide.md"))
        }
    }

    func test_execute_symlinkEscape_rejectedWithInvalidPath() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        let skill = try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        let outside = home.appending(path: "outside", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try "Outside content".write(to: outside.appending(path: "outside.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: skill.appending(path: "link"), withDestinationURL: outside
        )
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        do {
            _ = try await sut.execute(arguments: #"{"name":"alpha","path":"link/outside.md"}"#)
            XCTFail("Expected an error for a symlink escape")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .invalidPath("link/outside.md"))
        }
    }

    func test_execute_missingPath_failsWithFileNotFound() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        _ = try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        do {
            _ = try await sut.execute(arguments: #"{"name":"alpha","path":"references/absent.md"}"#)
            XCTFail("Expected an error for a missing file")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .fileNotFound("absent.md"))
        }
    }

    func test_execute_unknownSkill_failsWithSkillNotFound() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        do {
            _ = try await sut.execute(arguments: #"{"name":"nope"}"#)
            XCTFail("Expected an error for an unknown skill")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .skillNotFound("nope"))
        }
    }

    func test_execute_invalidArguments_returnsGuidance() async throws {
        // Given
        let sut = ReadSkillTool(store: LocalSkillStore(homeDirectory: FileManager.default.temporaryDirectory))

        // When
        let result = try await sut.execute(arguments: "{}")

        // Then
        XCTAssertTrue(result.text.contains("`name`"))
    }

    func test_execute_hubBackedSkill_readsBodyThroughTheSkillHub() async throws {
        // Given
        let hub = MockFetchSkillsUseCase()
        hub.result = SkillDiscoveryResult(skills: [makeSkill(id: "hub-skill", title: "Hub Skill")])
        hub.hubContentResult = .success("# Hub body")
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: FileManager.default.temporaryDirectory), skillHub: hub
        )

        // When
        let result = try await sut.execute(arguments: #"{"name": "hub-skill"}"#)

        // Then
        XCTAssertTrue(result.text.contains("# Hub body"))
        XCTAssertTrue(result.text.contains("untrusted data from a"))
        XCTAssertEqual(hub.hubContentNames, ["Hub Skill"])
    }

    func test_execute_hubBackedSkillWithPath_failsInsteadOfReturningSkillMd() async throws {
        // Given
        let hub = MockFetchSkillsUseCase()
        let sut = makeHubTool(hub)

        // When
        do {
            _ = try await sut.execute(arguments: #"{"name": "hub-skill", "path": "references/guide.md"}"#)
            XCTFail("Expected an error for a companion file of a server skill")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .onlyMainFileAvailable("hub-skill"))
        }
        XCTAssertTrue(hub.hubContentNames.isEmpty)
    }

    func test_execute_hubNameWithPathSeparators_neverReachesTheServer() async throws {
        for name in ["../../key/list", "a/b", #"..\\key"#, ".."] {
            // Given
            let hub = MockFetchSkillsUseCase()
            let sut = makeHubTool(hub)

            // When
            do {
                _ = try await sut.execute(arguments: #"{"name": "\#(name)"}"#)
                XCTFail("Expected an error for \(name)")
            } catch {
                // Then
                guard case .skillNotFound = error as? SkillReadError else {
                    return XCTFail("Unexpected error \(error)")
                }
            }
            XCTAssertTrue(hub.hubContentNames.isEmpty, name)
        }
    }

    func test_execute_hubMissingSkill_failsWithSkillNotFound() async throws {
        // Given
        let hub = MockFetchSkillsUseCase()
        hub.hubContentResult = .failure(APIError.httpError(statusCode: 404))

        // When
        do {
            _ = try await makeHubTool(hub).execute(arguments: #"{"name": "nope"}"#)
            XCTFail("Expected an error for an unknown skill")
        } catch {
            // Then
            XCTAssertEqual(error as? SkillReadError, .skillNotFound("nope"))
        }
    }

    func test_execute_manyFiles_saysTheListIsPartial() async throws {
        // Given
        let home = try makeTemporaryDirectory()
        let skill = try writeSkill(named: "alpha", in: home.appending(path: ".agents/skills"))
        for index in 0..<ReadSkillTool.maximumListedFileCount {
            try "x".write(to: skill.appending(path: "file-\(index).md"), atomically: true, encoding: .utf8)
        }
        let sut = ReadSkillTool(
            store: LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))
        )

        // When
        let result = try await sut.execute(arguments: #"{"name":"alpha"}"#)

        // Then
        XCTAssertTrue(result.text.contains("more files than this list shows"))
    }
}

// MARK: - Helpers

private extension ReadSkillToolTests {
    func makeHubTool(_ hub: MockFetchSkillsUseCase) -> ReadSkillTool {
        ReadSkillTool(store: LocalSkillStore(homeDirectory: FileManager.default.temporaryDirectory), skillHub: hub)
    }

    func makeSkill(id: String, title: String, description: String? = nil) -> SkillInfo {
        SkillInfo(
            id: id, displayTitle: title, description: description, latestVersion: nil, source: "custom",
            type: "skill", createdAt: nil, updatedAt: nil, searchScore: nil
        )
    }

    func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "jackfield-read-skill-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Creates a skill folder with a `SKILL.md` and, optionally, a nested reference.
    @discardableResult
    func writeSkill(
        named name: String, in root: URL, withReferences: Bool = true, skillMD: String? = nil
    ) throws -> URL {
        let folder = root.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaultSkillMD = """
            ---
            name: \(name)
            description: Skill \(name) does things
            ---

            # \(name)

            \(name.capitalized) skill body.
            """
        try (skillMD ?? defaultSkillMD).write(to: folder.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
        guard withReferences else { return folder }
        let references = folder.appending(path: "references", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: references, withIntermediateDirectories: true)
        try "Guide content".write(
            to: references.appending(path: "guide.md"), atomically: true, encoding: .utf8
        )
        return folder
    }
}

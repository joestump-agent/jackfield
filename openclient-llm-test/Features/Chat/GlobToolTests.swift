//
//  GlobToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class GlobToolTests: XCTestCase {
    private var root: URL!
    private var outside: URL!
    private let fileManager = FileManager.default

    override func setUp() async throws {
        try await super.setUp()
        let base = fileManager.temporaryDirectory.appending(path: "GlobToolTests-" + UUID().uuidString)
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

    private func makeFolder(_ relativePath: String) throws {
        try fileManager.createDirectory(
            at: try XCTUnwrap(root).appending(path: relativePath), withIntermediateDirectories: true
        )
    }

    private func makeFile(_ relativePath: String) throws {
        let url = try XCTUnwrap(root).appending(path: relativePath)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func arguments(_ object: [String: String]) -> String {
        let data = (try? JSONEncoder().encode(object)) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    private func tool() throws -> GlobTool {
        GlobTool(workspace: DesktopWorkspace(root: try XCTUnwrap(root)))
    }

    private func execute(_ arguments: String) async throws -> String {
        try await tool().execute(arguments: arguments).text
    }

    private func executeError(_ arguments: String) async throws -> GlobTool.ExecutionError? {
        do {
            _ = try await execute(arguments)
        } catch {
            return error as? GlobTool.ExecutionError
        }
        return nil
    }

    // MARK: - GlobPattern

    func test_matches_star_matchesWithinOneSegment() throws {
        // Given
        let pattern = try GlobPattern("*.swift")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "App.swift"))
        XCTAssertTrue(pattern.matches(relativePath: "a.b.swift"))
        XCTAssertFalse(pattern.matches(relativePath: "App.m"))
    }

    func test_matches_questionMarksMatchOneCharacter() throws {
        // Given
        let pattern = try GlobPattern("file?.txt")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "file1.txt"))
        XCTAssertTrue(pattern.matches(relativePath: "filex.txt"))
        XCTAssertFalse(pattern.matches(relativePath: "file.txt"))
        XCTAssertFalse(pattern.matches(relativePath: "file12.txt"))
    }

    func test_matches_characterRange_matchesInsideRangeOnly() throws {
        // Given
        let pattern = try GlobPattern("[a-c].txt")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "a.txt"))
        XCTAssertTrue(pattern.matches(relativePath: "c.txt"))
        XCTAssertFalse(pattern.matches(relativePath: "d.txt"))
        XCTAssertFalse(pattern.matches(relativePath: "A.txt"))
    }

    func test_matches_negatedCharacterClass_matchesOutsideClass() throws {
        // Given
        let pattern = try GlobPattern("[!x].txt")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "a.txt"))
        XCTAssertFalse(pattern.matches(relativePath: "x.txt"))
    }

    func test_matches_characterList_matchesAnyMember() throws {
        // Given
        let pattern = try GlobPattern("[abc].txt")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "b.txt"))
        XCTAssertFalse(pattern.matches(relativePath: "d.txt"))
    }

    func test_matches_doubleStar_matchesAtRootAndAnyDepth() throws {
        // Given
        let pattern = try GlobPattern("**/*.swift")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "a.swift"))
        XCTAssertTrue(pattern.matches(relativePath: "x/y/a.swift"))
        XCTAssertFalse(pattern.matches(relativePath: "x/y/a.m"))
    }

    func test_matches_doubleStarInsidePattern_matchesZeroOrMoreFolders() throws {
        // Given
        let pattern = try GlobPattern("src/**/*.swift")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "src/a.swift"))
        XCTAssertTrue(pattern.matches(relativePath: "src/deep/er/a.swift"))
        XCTAssertFalse(pattern.matches(relativePath: "a.swift"))
        XCTAssertFalse(pattern.matches(relativePath: "tests/a.swift"))
    }

    func test_matches_patternWithoutSlash_matchesFileNameAtAnyDepth() throws {
        // Given
        let pattern = try GlobPattern("README.md")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "README.md"))
        XCTAssertTrue(pattern.matches(relativePath: "docs/README.md"))
        XCTAssertFalse(pattern.matches(relativePath: "docs/README.txt"))
    }

    func test_matches_leadingSlash_isAnchoredToTheRoot() throws {
        // Given
        let pattern = try GlobPattern("/README.md")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "README.md"))
        XCTAssertFalse(pattern.matches(relativePath: "docs/README.md"))
    }

    func test_matches_literalSegments_doNotCrossFolderBoundaries() throws {
        // Given
        let pattern = try GlobPattern("src/*.swift")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "src/a.swift"))
        XCTAssertFalse(pattern.matches(relativePath: "src/sub/a.swift"))
    }

    func test_matches_literalDots_areNotWildcards() throws {
        // Given
        let pattern = try GlobPattern("a.swift")

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: "a.swift"))
        XCTAssertFalse(pattern.matches(relativePath: "aXswift"))
    }

    func test_init_emptyLongOrBackslashPattern_throws() {
        // Given
        let tooLong = String(repeating: "a", count: GlobPattern.maxLength + 1)

        // When / Then
        XCTAssertThrowsError(try GlobPattern("")) { error in
            XCTAssertEqual(error as? GlobPattern.PatternError, .invalidPattern)
        }
        XCTAssertThrowsError(try GlobPattern(tooLong))
        XCTAssertThrowsError(try GlobPattern("src\\*.swift"))
    }

    // MARK: - Definition

    func test_definition_isGlobWithRequiredPatternOnly() throws {
        // Given
        let definition = try tool().definition

        // When / Then
        XCTAssertEqual(definition.function.name, BuiltInTool.glob.rawValue)
        XCTAssertEqual(definition.function.parameters.type, "object")
        XCTAssertEqual(definition.function.parameters.required, ["pattern"])
        guard case .allowed(false)? = definition.function.parameters.additionalProperties else {
            return XCTFail("additionalProperties must be false")
        }
        XCTAssertEqual(definition.function.parameters.properties["pattern"]?.type, "string")
        XCTAssertEqual(definition.function.parameters.properties["path"]?.type, "string")
        XCTAssertEqual(definition.function.parameters.properties["include_ignored"]?.type, "boolean")
    }

    func test_builtInTool_glob_isAlwaysAllowedWithGuidance() {
        // Given / When / Then
        XCTAssertEqual(BuiltInTool(rawValue: "glob"), .glob)
        XCTAssertEqual(BuiltInTool.glob.defaultPermission, .alwaysAllow)
        XCTAssertTrue(BuiltInTool.glob.agentGuidance.contains("glob"))
    }

    // MARK: - Argument validation

    func test_execute_unknownKey_throwsInvalidArguments() async throws {
        // Given / When / Then
        let error = try await executeError(arguments(["pattern": "*.swift", "limit": "5"]))

        // Then
        XCTAssertEqual(error, .invalidArguments)
    }

    func test_execute_nonStringOrNonObjectArguments_throwInvalidArguments() async throws {
        // Given
        let tool = try tool()

        // When / Then
        let invalid = ["[]", "42", "{", "{\"pattern\": 5}", "{\"pattern\": \"*.txt\", \"path\": 3}"]
        for arguments in invalid + ["{\"pattern\": \"*.txt\", \"path\": null}"] {
            do {
                _ = try await tool.execute(arguments: arguments)
                XCTFail("Expected \(arguments) to fail")
            } catch {
                XCTAssertEqual(error as? GlobTool.ExecutionError, .invalidArguments)
            }
        }
    }

    func test_execute_blankPatternOrPath_throwsInvalidArguments() async throws {
        // Given / When
        let blankPattern = try await executeError(arguments(["pattern": "  "]))
        let blankPath = try await executeError(arguments(["pattern": "*.swift", "path": " "]))

        // Then
        XCTAssertEqual(blankPattern, .invalidArguments)
        XCTAssertEqual(blankPath, .invalidArguments)
    }

    func test_execute_invalidPattern_throwsInvalidPattern() async throws {
        // Given
        let tool = try tool()

        // When / Then
        do {
            _ = try await tool.execute(arguments: arguments(["pattern": "src\\*.swift"]))
            XCTFail("Expected the pattern to fail")
        } catch {
            XCTAssertEqual(error as? GlobPattern.PatternError, .invalidPattern)
        }
    }

    // MARK: - Search folder

    func test_execute_pathOutsideWorkspace_throwsOutsideWorkspace() async throws {
        // Given
        let tool = try tool()

        // When / Then
        do {
            _ = try await tool.execute(arguments: arguments(["pattern": "*", "path": "../outside"]))
            XCTFail("Expected the path to fail")
        } catch {
            XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace)
        }
    }

    func test_execute_missingPath_throwsMissingFolder() async throws {
        // Given / When
        let error = try await executeError(arguments(["pattern": "*", "path": "nope"]))

        // Then
        XCTAssertEqual(error, .missingFolder("nope"))
    }

    func test_execute_pathIsFile_throwsNotAFolder() async throws {
        // Given
        try makeFile("file.txt")

        // When
        let error = try await executeError(arguments(["pattern": "*", "path": "file.txt"]))

        // Then
        XCTAssertEqual(error, .notAFolder("file.txt"))
    }

    // MARK: - Results

    func test_execute_matchingTree_listsSortedPathsWithSlashOnFolders() async throws {
        // Given
        try makeFile("Sources/Zeta.swift")
        try makeFile("Sources/alpha.swift")
        try makeFile("Tests/Beta.swift")
        try makeFile("README.md")

        // When
        let text = try await execute(arguments(["pattern": "**/*.swift"]))

        // Then
        XCTAssertEqual(text, "Sources/alpha.swift\nSources/Zeta.swift\nTests/Beta.swift")
    }

    func test_execute_pathSearchesOnlyThatFolder() async throws {
        // Given
        try makeFile("Sources/a.swift")
        try makeFile("Tests/b.swift")

        // When
        let text = try await execute(arguments(["pattern": "*.swift", "path": "Sources"]))

        // Then
        XCTAssertEqual(text, "a.swift")
    }

    func test_execute_folderPattern_endsFoldersWithASlash() async throws {
        // Given
        try makeFolder("Sources/App")
        try makeFile("Sources/App/a.swift")

        // When
        let text = try await execute(arguments(["pattern": "**/App"]))

        // Then
        XCTAssertEqual(text, "Sources/App/")
    }

    func test_execute_gitFolderIsSkippedWhileHiddenFilesAreListed() async throws {
        // Given
        try makeFile(".git/config")
        try makeFile(".git/objects/ab/cd")
        try makeFile(".env")
        try makeFolder(".hidden")
        try makeFile("Sources/a.swift")

        // When
        let text = try await execute(arguments(["pattern": "**/*"]))

        // Then
        XCTAssertTrue(text.hasSuffix(".env\n.hidden/\nSources/\nSources/a.swift"))
        XCTAssertFalse(text.contains(".git"))
    }

    func test_execute_noMatches_returnsNoMatchesMessage() async throws {
        // Given
        try makeFile("README.md")

        // When
        let text = try await execute(arguments(["pattern": "**/*.nope"]))

        // Then
        XCTAssertEqual(text, "No matches for **/*.nope.")
    }

    func test_execute_exactlyCapMatches_showsNoMarker() async throws {
        // Given
        for index in 0..<GlobTool.maxMatches {
            try makeFile(String(format: "m%03d.swift", index))
        }
        try makeFile("unmatched.txt")

        // When
        let text = try await execute(arguments(["pattern": "*.swift"]))

        // Then
        XCTAssertEqual(text.split(separator: "\n").count, GlobTool.maxMatches)
        XCTAssertFalse(text.contains("more matches"))

        // Given
        try makeFile("zzz-extra.swift")

        // When / Then
        let extended = try await execute(arguments(["pattern": "*.swift"]))
        XCTAssertTrue(extended.hasSuffix("[... more matches not shown ...]"))
    }

    func test_execute_rootUnderSymlinkedAncestor_listsEntries() async throws {
        // Given
        try makeFile("top.txt")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: try XCTUnwrap(root).path, isDirectory: &isDirectory) else {
            return
        }
        let realRoot = try XCTUnwrap(try XCTUnwrap(root).path.withCString { pointer -> String? in
            guard let resolved = realpath(pointer, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        })
        let workspace = DesktopWorkspace(root: URL(fileURLWithPath: realRoot, isDirectory: true))
        let tool = GlobTool(workspace: workspace)

        // When
        let text = try await tool.execute(arguments: arguments(["pattern": "*.txt"])).text

        // Then
        XCTAssertEqual(text, "top.txt")
    }

    func test_matches_manyDoubleStarSegments_finishesWithoutExponentialBacktracking() throws {
        // Given
        let pattern = try GlobPattern(String(repeating: "**/", count: 200) + "*.swift")
        let deepPath = String(repeating: "a/", count: 60) + "x.swift"

        // When / Then
        XCTAssertTrue(pattern.matches(relativePath: deepPath))
        XCTAssertFalse(pattern.matches(relativePath: deepPath + ".m"))
    }

    // MARK: - Escaping and bounds

    func test_execute_nameWithControlCharacters_escapesThemIntoOneResultLine() async throws {
        // Given
        try makeFile("bad\nname.swift")
        try makeFile("plain.swift")

        // When
        let text = try await execute(arguments(["pattern": "*.swift"]))
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        // Then
        XCTAssertEqual(lines.map(String.init), ["bad\\nname.swift", "plain.swift"])
    }

    func test_execute_noMatchesWithControlCharacters_escapesThePattern() async throws {
        // Given / When
        let text = try await execute(arguments(["pattern": "nope\nforged"]))

        // Then
        XCTAssertEqual(text, "No matches for nope\\nforged.")
        XCTAssertFalse(text.contains("\n"))
    }

    func test_execute_missingPathWithControlCharacters_escapesPathInError() async throws {
        // When
        let error = try await executeError(arguments(["pattern": "*", "path": "bad\nfolder"]))

        // Then
        XCTAssertEqual(error, .missingFolder("bad\nfolder"))
        XCTAssertEqual(
            error?.errorDescription,
            "The folder \"bad\\nfolder\" does not exist in the coding folder."
        )
    }

    func test_execute_symlinkOutsideWorkspace_isNotListed() async throws {
        // Given
        try Data("x".utf8).write(to: try XCTUnwrap(outside).appending(path: "secret.swift"))
        try fileManager.createSymbolicLink(
            at: try XCTUnwrap(root).appending(path: "escape"),
            withDestinationURL: try XCTUnwrap(outside)
        )
        try fileManager.createSymbolicLink(
            at: try XCTUnwrap(root).appending(path: "secret-link.swift"),
            withDestinationURL: try XCTUnwrap(outside).appending(path: "secret.swift")
        )
        try makeFile("inside.swift")

        // When
        let text = try await execute(arguments(["pattern": "**/*"]))

        // Then
        XCTAssertEqual(text, "inside.swift")
    }

    func test_execute_patternWithParentSegments_cannotMatchOutsideWorkspace() async throws {
        // Given
        try Data("x".utf8).write(to: try XCTUnwrap(outside).appending(path: "secret.swift"))
        try makeFile("inside.swift")

        // When
        let relative = try await execute(arguments(["pattern": "../outside/*.swift"]))
        let deep = try await execute(arguments(["pattern": "../../**/*.swift"]))

        // Then
        XCTAssertEqual(relative, "No matches for ../outside/*.swift.")
        XCTAssertEqual(deep, "No matches for ../../**/*.swift.")
    }

    func test_execute_walkStopsAtVisitedEntryCap() async throws {
        // Given
        for index in 0...GlobTool.maxVisitedEntries {
            try Data().write(to: try XCTUnwrap(root).appending(path: String(format: "f%05d.txt", index)))
        }

        // When
        let text = try await execute(arguments(["pattern": "*.swift"]))

        // Then
        XCTAssertEqual(text, "[... more matches not shown ...]")
    }

    func test_execute_moreMatchesThanCap_endsWithMarkerWithinLimit() async throws {
        // Given
        for index in 0..<(GlobTool.maxMatches + 5) {
            try makeFile(String(format: "f%03d.swift", index))
        }

        // When
        let text = try await execute(arguments(["pattern": "*.swift"]))

        // Then
        let lines = text.split(separator: "\n")
        XCTAssertEqual(lines.last, "[... more matches not shown ...]")
        XCTAssertEqual(lines.count, GlobTool.maxMatches + 1)
        XCTAssertLessThanOrEqual(text.count, DesktopCodingTools.resultCharacterLimit)
        XCTAssertEqual(lines.first, "f000.swift")
    }

    // MARK: - Generated trees and .gitignore

    func test_execute_generatedFoldersAreSkippedByDefault() async throws {
        // Given
        try makeFile("README.md")
        try makeFile("Sources/App.swift")
        try makeFile(".build/checkouts/Package.swift")
        try makeFile("DerivedData/Build/Products/App.nib")
        try makeFile("node_modules/pkg/index.js")
        try makeFile(".venv/lib/python.py")
        try makeFile("__pycache__/mod.pyc")
        try makeFile("target/release/bin")
        try makeFile(".worktrees/other/agent.md")
        try makeFile(".swiftpm/package.swift")
        try makeFile(".claude/worktrees/nested/file.md")
        try makeFile(".git/config")

        // When
        let text = try await execute(arguments(["pattern": "**/*"]))

        // Then
        XCTAssertEqual(text, ".claude/\nREADME.md\nSources/\nSources/App.swift")
    }

    func test_execute_includeIgnored_listsGeneratedFolderContents() async throws {
        // Given
        try makeFile("Sources/App.swift")
        try makeFile(".build/checkouts/Package.swift")
        try makeFile("node_modules/pkg/index.js")
        try makeFile(".git/config")

        // When
        let text = try await execute(#"{"pattern": "**/*", "include_ignored": true}"#)

        // Then
        XCTAssertEqual(
            text,
            ".build/\n.build/checkouts/\n.build/checkouts/Package.swift\n" +
            ".git/\n.git/config\n" +
            "node_modules/\nnode_modules/pkg/\nnode_modules/pkg/index.js\n" +
            "Sources/\nSources/App.swift"
        )
    }

    func test_execute_gitignoreRules_skipIgnoredEntriesAndReincludeNegated() async throws {
        // Given
        try makeFile("keep.swift")
        try makeFile("build/output.o")
        try makeFile("src/main.swift")
        try makeFile("src/debug.txt")
        try makeFile("logs/app.log")
        try makeFile("important.log")
        try Data("build/\n*.log\n!important.log\ndebug.txt\n".utf8)
            .write(to: try XCTUnwrap(root).appending(path: ".gitignore"))

        // When
        let text = try await execute(arguments(["pattern": "**/*"]))

        // Then
        XCTAssertEqual(text, ".gitignore\nimportant.log\nkeep.swift\nlogs/\nsrc/\nsrc/main.swift")
    }

    func test_execute_nestedGitignore_overridesRootRules() async throws {
        // Given
        try Data("*.txt\n".utf8).write(to: try XCTUnwrap(root).appending(path: ".gitignore"))
        try makeFile("a.txt")
        try makeFile("src/b.txt")
        try Data("!b.txt\n".utf8).write(to: try XCTUnwrap(root).appending(path: "src/.gitignore"))

        // When
        let text = try await execute(arguments(["pattern": "**/*"]))

        // Then
        XCTAssertEqual(text, ".gitignore\nsrc/\nsrc/.gitignore\nsrc/b.txt")
    }

    func test_execute_includeIgnored_skipsGitignoreMatching() async throws {
        // Given
        try Data("*.txt\n".utf8).write(to: try XCTUnwrap(root).appending(path: ".gitignore"))
        try makeFile("a.txt")
        try makeFile("b.swift")

        // When
        let text = try await execute(#"{"pattern": "**/*", "include_ignored": true}"#)

        // Then
        XCTAssertEqual(text, ".gitignore\na.txt\nb.swift")
    }

    func test_execute_includeIgnoredWrongType_throwsInvalidArguments() async throws {
        // Given / When
        let string = try await executeError(#"{"pattern": "*.swift", "include_ignored": "yes"}"#)
        let number = try await executeError(#"{"pattern": "*.swift", "include_ignored": 1}"#)

        // Then
        XCTAssertEqual(string, .invalidArguments)
        XCTAssertEqual(number, .invalidArguments)
    }

    func test_execute_rootGitignoreRules_alsoApplyToSubfolderSearch() async throws {
        // Given
        try Data("*.log\n".utf8).write(to: try XCTUnwrap(root).appending(path: ".gitignore"))
        try makeFile("Sources/App.swift")
        try makeFile("Sources/debug.log")

        // When
        let text = try await execute(arguments(["pattern": "**/*", "path": "Sources"]))

        // Then
        XCTAssertEqual(text, "App.swift")
    }

    func test_execute_moreEntriesThanVisitedCap_boundsWalkAndMarksTruncation() async throws {
        // Given: one match and more entries than the visited cap, so the walk stops at the cap
        // and reports the cut-off.
        try makeFile("needle.swift")
        for index in 0..<10_400 {
            try makeFile(String(format: "bulk_%05d.txt", index))
        }

        // When
        let text = try await execute(arguments(["pattern": "*.swift"]))

        // Then
        let lines = text.split(separator: "\n")
        XCTAssertEqual(lines.first, "needle.swift")
        XCTAssertEqual(lines.last, "[... more matches not shown ...]")
    }

}

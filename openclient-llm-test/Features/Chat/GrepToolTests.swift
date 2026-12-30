//
//  GrepToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class GrepToolTests: XCTestCase {
    private var base: URL!
    private var root: URL!
    private var outside: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        try super.setUpWithError()
        base = fileManager.temporaryDirectory.appending(path: "GrepToolTests-" + UUID().uuidString)
        root = base.appending(path: "root", directoryHint: .isDirectory)
        outside = base.appending(path: "outside", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let base {
            try? fileManager.removeItem(at: base)
        }
        try super.tearDownWithError()
    }

    // MARK: - Definition

    func test_definition_defaults_namesGrepWithRequiredPatternOnly() {
        // Given
        let tool = makeTool()

        // When
        let function = tool.definition.function

        // Then
        XCTAssertEqual(function.name, "grep")
        XCTAssertEqual(function.parameters.type, "object")
        XCTAssertEqual(function.parameters.required, ["pattern"])
        XCTAssertEqual(Set(function.parameters.properties.keys),
                       ["pattern", "path", "glob", "output_mode", "ignore_case", "context_lines"])
        XCTAssertEqual(function.parameters.properties["pattern"]?.type, "string")
        XCTAssertEqual(function.parameters.properties["context_lines"]?.type, "integer")
        XCTAssertEqual(function.parameters.properties["ignore_case"]?.type, "boolean")
        XCTAssertEqual(function.parameters.properties["output_mode"]?.enum, ["content", "files", "count"])
        guard case .allowed(false)? = function.parameters.additionalProperties else {
            return XCTFail("grep must not allow additional properties")
        }
    }

    // MARK: - Validation

    func test_execute_unknownKey_throwsUnknownArgument() async {
        // Given / When / Then
        await assertError(.unknownArgument, arguments: #"{"pattern":"a","regex":"b"}"#)
    }

    func test_execute_nonObjectJSON_throwsInvalidArguments() async {
        // Given / When / Then
        await assertError(.invalidArguments, arguments: #"["a"]"#)
        await assertError(.invalidArguments, arguments: "not json")
    }

    func test_execute_blankOrMissingPattern_throws() async {
        // Given / When / Then
        await assertError(.blankPattern, arguments: #"{"pattern":"  "}"#)
        await assertError(.invalidArgument("pattern"), arguments: #"{"path":"."}"#)
        await assertError(.patternTooLong, arguments: #"{"pattern":"\#(String(repeating: "a", count: 1_001))"}"#)
    }

    func test_execute_invalidRegex_throwsInvalidRegex() async {
        // Given / When / Then
        await assertError(.invalidRegex("("), arguments: #"{"pattern":"("}"#)
    }

    func test_execute_invalidOutputMode_throwsInvalidOutputMode() async {
        // Given / When / Then
        await assertError(.invalidOutputMode, arguments: #"{"pattern":"a","output_mode":"json"}"#)
        await assertError(.invalidArgument("output_mode"), arguments: #"{"pattern":"a","output_mode":3}"#)
    }

    func test_execute_contextLinesOutOfRangeOrWrongType_throws() async {
        // Given / When / Then
        await assertError(.invalidContextLines, arguments: #"{"pattern":"a","context_lines":6}"#)
        await assertError(.invalidContextLines, arguments: #"{"pattern":"a","context_lines":-1}"#)
        await assertError(.invalidArgument("context_lines"), arguments: #"{"pattern":"a","context_lines":"2"}"#)
        await assertError(.invalidArgument("context_lines"), arguments: #"{"pattern":"a","context_lines":2.5}"#)
        await assertError(.invalidArgument("ignore_case"), arguments: #"{"pattern":"a","ignore_case":1}"#)
    }

    func test_execute_globWithDoubleStarOrSlashes_throwsInvalidGlob() async {
        // Given / When / Then
        await assertError(.invalidGlob, arguments: #"{"pattern":"a","glob":"**/*.swift"}"#)
        await assertError(.invalidGlob, arguments: #"{"pattern":"a","glob":""}"#)
    }

    func test_execute_pathOutsideWorkspace_throwsOutsideWorkspace() async {
        // Given
        let tool = makeTool()

        // When / Then
        do {
            _ = try await tool.execute(arguments: #"{"pattern":"a","path":"../outside"}"#)
            XCTFail("Expected outsideWorkspace")
        } catch {
            XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace)
        }
    }

    func test_execute_missingPath_throwsPathNotFound() async {
        // Given / When / Then
        await assertError(.pathNotFound("nope/missing.txt"), arguments: #"{"pattern":"a","path":"nope/missing.txt"}"#)
    }

    // MARK: - Confinement and limits

    func test_execute_symlinkToFileOutsideFolder_isNotSearched() async throws {
        // Given
        try Data("needle secret\n".utf8).write(to: outside.appending(path: "secret.txt"))
        try fileManager.createSymbolicLink(
            at: child("notes.txt"), withDestinationURL: outside.appending(path: "secret.txt")
        )

        // When
        let text = try await run(#"{"pattern":"needle"}"#)

        // Then
        XCTAssertEqual(text, "No matches for needle.\n")
    }

    func test_execute_pathIsSymlinkToOutsideFile_isRefusedAsOutsideWorkspace() async throws {
        // Given
        try Data("needle secret\n".utf8).write(to: outside.appending(path: "secret.txt"))
        try fileManager.createSymbolicLink(
            at: child("notes.txt"), withDestinationURL: outside.appending(path: "secret.txt")
        )

        // When / Then
        do {
            _ = try await run(#"{"pattern":"needle","path":"notes.txt"}"#)
            XCTFail("Expected outsideWorkspace")
        } catch {
            XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace)
        }
    }

    func test_execute_nestedQuantifierPattern_isRefusedBeforeAnyFileIsRead() async {
        // Given / When / Then
        await assertError(.unsafeRegex("(a+)+$"), arguments: #"{"pattern":"(a+)+$"}"#)
        await assertError(.unsafeRegex("(?:ab*){2,3}c"), arguments: #"{"pattern":"(?:ab*){2,3}c"}"#)
    }

    func test_execute_ordinaryPatterns_areAccepted() async throws {
        // Given
        try write("aaab\n", to: "a.txt")
        try write("x(a+)+$ literal\n", to: "b.txt")

        // When / Then
        _ = try await run(#"{"pattern":"(a|b)+c?"}"#)
        _ = try await run(#"{"pattern":"[a-z]+\\d{2,4}"}"#)
    }

    func test_execute_globWithSlash_isRefused() async {
        // Given / When / Then
        await assertError(.invalidGlob, arguments: #"{"pattern":"a","glob":"src/*.swift"}"#)
    }

    func test_execute_contextLinesFractionOrBoolean_isWrongType() async {
        // Given / When / Then
        await assertError(.invalidArgument("context_lines"), arguments: #"{"pattern":"a","context_lines":2.0}"#)
        await assertError(.invalidArgument("context_lines"), arguments: #"{"pattern":"a","context_lines":true}"#)
    }

    func test_execute_controlCharactersInMatchedLine_areEscaped() async throws {
        // Given
        try write("needle \u{1B}[31mred\u{1B}[0m\rnext\n", to: "ansi.txt")

        // When / Then
        let text = try await run(#"{"pattern":"needle"}"#)
        XCTAssertEqual(text, "ansi.txt:1: needle \\x1B[31mred\\x1B[0m\\rnext\n")
    }

    func test_execute_filesModeWithControlCharacters_escapesPaths() async throws {
        // Given
        try write("match\n", to: "bad\nname.txt")
        try write("match\n", to: "plain.txt")

        // When
        let text = try await run(#"{"pattern":"match","output_mode":"files"}"#)

        // Then
        XCTAssertEqual(text, "bad\\nname.txt\nplain.txt\n")
    }

    func test_execute_countModeWithControlCharacters_escapesPaths() async throws {
        // Given
        try write("a\na\n", to: "bad\nname.txt")
        try write("a\n", to: "plain.txt")

        // When
        let text = try await run(#"{"pattern":"a","output_mode":"count"}"#)

        // Then
        XCTAssertEqual(text, "bad\\nname.txt:2\nplain.txt:1\n")
    }

    func test_execute_noMatchesWithControlCharacters_escapesThePattern() async throws {
        // When
        let text = try await run(#"{"pattern":"nope\nforged"}"#)

        // Then
        XCTAssertEqual(text, "No matches for nope\\nforged.\n")
    }

    func test_execute_missingPathWithControlCharacters_escapesPathInError() async throws {
        // When
        do {
            _ = try await makeTool().execute(arguments: #"{"pattern":"a","path":"bad\nfolder"}"#)
            XCTFail("Expected pathNotFound")
        } catch let error as GrepTool.ExecutionError {
            // Then
            XCTAssertEqual(error, .pathNotFound("bad\nfolder"))
            XCTAssertEqual(
                error.errorDescription,
                "Nothing exists at `bad\\nfolder` in the coding folder. Check the path with `ls` or `glob`."
            )
        }
    }

    func test_execute_invalidRegexWithControlCharacters_escapesPatternInError() async throws {
        // When
        do {
            _ = try await makeTool().execute(arguments: #"{"pattern":"(\n"}"#)
            XCTFail("Expected invalidRegex")
        } catch let error as GrepTool.ExecutionError {
            // Then
            XCTAssertEqual(error, .invalidRegex("(\n"))
            XCTAssertEqual(
                error.errorDescription,
                "The pattern `(\\n` is not a valid regular expression. Check the escaping and parentheses, " +
                    "then try again."
            )
        }
    }

    func test_execute_contentNestedFiles_reportsMatchesAndSkipsBinaryAndGit() async throws {
        // Given
        try write("let needle = 1\nlet other = 2\n", to: "Sources/App/main.swift")
        try write("first\nneedle found\n", to: "README.md")
        try write("needle\u{0}binary", to: "blob.bin")
        try write("needle in git\n", to: ".git/config")
        try Data([0x61, 0xFF, 0x62, 0x20, 0x6E, 0x65, 0x65, 0x64, 0x6C, 0x65]).write(to: child("latin.txt"))

        // When
        let text = try await run(#"{"pattern":"needle"}"#)

        // Then
        XCTAssertEqual(text, "README.md:2: needle found\n\nSources/App/main.swift:1: let needle = 1\n")
    }

    func test_execute_ignoreCase_matchesUpperAndLowerCase() async throws {
        // Given
        try write("HELLO world\nhello again\nbye\n", to: "Greeting.swift")

        // When
        let sensitive = try await run(#"{"pattern":"hello"}"#)
        let insensitive = try await run(#"{"pattern":"hello","ignore_case":true}"#)

        // Then
        XCTAssertEqual(sensitive, "Greeting.swift:2: hello again\n")
        XCTAssertEqual(insensitive, "Greeting.swift:1: HELLO world\nGreeting.swift:2: hello again\n")
    }

    func test_execute_globFilter_searchesMatchingNamesOnly() async throws {
        // Given
        try write("match\n", to: "a.swift")
        try write("match\n", to: "a.txt")
        try write("match\n", to: "nested/bc.swift")

        // When
        let star = try await run(#"{"pattern":"match","glob":"*.swift"}"#)
        let question = try await run(#"{"pattern":"match","glob":"?.txt"}"#)

        // Then
        XCTAssertEqual(star, "a.swift:1: match\n\nnested/bc.swift:1: match\n")
        XCTAssertEqual(question, "a.txt:1: match\n")
    }

    func test_execute_singleFilePath_searchesThatFileWithoutGlob() async throws {
        // Given
        try write("one\ntwo\n", to: "docs/list.txt")
        try write("two\n", to: "other.txt")

        // When
        let text = try await run(#"{"pattern":"two","path":"docs/list.txt"}"#)

        // Then
        XCTAssertEqual(text, "docs/list.txt:2: two\n")
    }

    func test_execute_contextLines_printsContextWithDashSeparator() async throws {
        // Given
        try write("one\r\ntwo\r\nthree needle\r\nfour\r\nfive\r\n", to: "poem.txt")

        // When
        let one = try await run(#"{"pattern":"needle","context_lines":1}"#)
        let five = try await run(#"{"pattern":"needle","context_lines":5}"#)

        // Then
        XCTAssertEqual(one, "poem.txt-2- two\npoem.txt:3: three needle\npoem.txt-4- four\n")
        XCTAssertEqual(five, "poem.txt-1- one\npoem.txt-2- two\npoem.txt:3: three needle\n" +
            "poem.txt-4- four\npoem.txt-5- five\n")
    }

    func test_execute_longMatch_truncatesLine() async throws {
        // Given
        let filler = String(repeating: "x", count: 600)
        try write("start \(filler)\n", to: "long.txt")

        // When
        let text = try await run(#"{"pattern":"start"}"#)

        // Then
        let line = try XCTUnwrap(text.components(separatedBy: "\n").first)
        XCTAssertTrue(line.hasSuffix("..."))
        XCTAssertEqual(line.count, "long.txt:1: ".count + 500 + 3)
    }

    func test_execute_noMatches_saysNoMatches() async throws {
        // Given
        try write("nothing here\n", to: "a.txt")

        // When
        let text = try await run(#"{"pattern":"absent"}"#)

        // Then
        XCTAssertEqual(text, "No matches for absent.\n")
    }

    // MARK: - Files and count modes

    func test_execute_filesMode_listsPathsOnly() async throws {
        // Given
        try write("match\nmatch\n", to: "b.txt")
        try write("match\n", to: "a.txt")
        try write("none\n", to: "c.txt")

        // When
        let text = try await run(#"{"pattern":"match","output_mode":"files"}"#)

        // Then
        XCTAssertEqual(text, "a.txt\nb.txt\n")
    }

    func test_execute_countMode_sortsByCountThenPath() async throws {
        // Given
        try write("a\na\na\n", to: "zebra.txt")
        try write("a\n", to: "solo.txt")
        try write("a\na\na\n", to: "apple.txt")

        // When
        let text = try await run(#"{"pattern":"a","output_mode":"count"}"#)

        // Then
        XCTAssertEqual(text, "apple.txt:3\nzebra.txt:3\nsolo.txt:1\n")
    }

    func test_execute_manyMatchesInOneFile_capsAt200LinesWithMarker() async throws {
        // Given
        let lines = (1...300).map { "hit \($0)\n" }.joined()
        try write(lines, to: "many.txt")

        // When
        let text = try await run(#"{"pattern":"hit"}"#)
        let printed = text.components(separatedBy: "\n").filter { $0.hasPrefix("many.txt:") }

        // Then
        XCTAssertEqual(printed.count, GrepSearch.maxReportedLines)
        XCTAssertEqual(printed.last, "many.txt:200: hit 200")
        XCTAssertTrue(text.hasSuffix(GrepSearch.truncatedMarker + "\n"))
        XCTAssertLessThan(text.count, DesktopCodingTools.resultCharacterLimit)
    }

    // MARK: - Built-in metadata

    func test_builtInTool_grep_isReadOnlyAlwaysAllowedAndGuided() {
        // Given / When / Then
        XCTAssertEqual(BuiltInTool(rawValue: "grep"), .grep)
        XCTAssertEqual(BuiltInTool.grep.defaultPermission, .alwaysAllow)
        XCTAssertEqual(BuiltInTool.grep.symbolName, "text.magnifyingglass")
        XCTAssertTrue(BuiltInTool.grep.isDesktopCodingTool)
        XCTAssertTrue(BuiltInTool.grep.agentGuidance.contains("grep"))
        XCTAssertTrue(BuiltInTool.grep.agentGuidance.hasSuffix("\n"))
    }

    // MARK: - Helpers

    private func makeTool() -> GrepTool {
        GrepTool(workspace: DesktopWorkspace(root: root))
    }

    private func child(_ path: String) -> URL {
        root.appending(path: path)
    }

    private func write(_ text: String, to path: String) throws {
        let url = child(path)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func run(_ arguments: String) async throws -> String {
        try await makeTool().execute(arguments: arguments).text
    }

    private func assertError(_ expected: GrepTool.ExecutionError, arguments: String, line: UInt = #line) async {
        do {
            _ = try await makeTool().execute(arguments: arguments)
            XCTFail("Expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? GrepTool.ExecutionError, expected, line: line)
        }
    }
}

//
//  DesktopWorkspaceTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class DesktopWorkspaceTests: XCTestCase {
    private var root: URL!
    private var outside: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = fileManager.temporaryDirectory.appending(path: "DesktopWorkspaceTests-" + UUID().uuidString)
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

    func test_resolve_relativePath_isInsideWorkspace() throws {
        // Given
        let workspace = DesktopWorkspace(root: try XCTUnwrap(root))

        // When
        let resolved = try workspace.resolve("Sources/App/main.swift")

        // Then
        XCTAssertEqual(resolved.path, try XCTUnwrap(root).appending(path: "Sources/App/main.swift").path)
    }

    func test_resolve_emptyPath_isWorkspaceRoot() throws {
        // Given
        let workspace = DesktopWorkspace(root: try XCTUnwrap(root))

        // When / Then
        XCTAssertEqual(try workspace.resolve("  "), workspace.root)
    }

    func test_resolve_relativePathWithLeadingSpace_isInsideWorkspace() throws {
        // Given
        let workspace = DesktopWorkspace(root: try XCTUnwrap(root))
        let spaced = try XCTUnwrap(root).appending(path: " spaced.txt")
        try Data("x".utf8).write(to: spaced)

        // When / Then
        XCTAssertEqual(try workspace.resolve(" spaced.txt").path, spaced.path)
    }

    func test_resolve_rootWorkspace_acceptsEveryPath() throws {
        // Given
        let workspace = DesktopWorkspace(root: URL(fileURLWithPath: "/", isDirectory: true))

        // When / Then
        XCTAssertEqual(try workspace.resolve(""), workspace.root)
        XCTAssertEqual(try workspace.resolve("Users").path, "/Users")
        XCTAssertNoThrow(try workspace.resolve("private/etc/hosts"))
    }

    func test_resolve_absolutePathInsideWorkspace_isAccepted() throws {
        // Given
        let workspace = DesktopWorkspace(root: try XCTUnwrap(root))
        let expected = try XCTUnwrap(root).appending(path: "README.md")

        // When / Then
        XCTAssertEqual(try workspace.resolve(expected.path), expected)
    }

    func test_resolve_parentTraversalOutsideWorkspace_throwsOutsideWorkspace() throws {
        // Given
        let workspace = DesktopWorkspace(root: try XCTUnwrap(root))

        // When / Then
        XCTAssertThrowsError(try workspace.resolve("../outside/secret.txt")) { error in
            XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace)
        }
        XCTAssertThrowsError(try workspace.resolve(try XCTUnwrap(outside).path)) { error in
            XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace)
        }
    }

    func test_resolve_symlinkLeadingOutsideWorkspace_throwsOutsideWorkspace() throws {
        // Given
        let link = try XCTUnwrap(root).appending(path: "escape")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: try XCTUnwrap(outside))
        let workspace = DesktopWorkspace(root: try XCTUnwrap(root))

        // When / Then
        XCTAssertThrowsError(try workspace.resolve("escape/secret.txt")) { error in
            XCTAssertEqual(error as? DesktopWorkspaceError, .outsideWorkspace)
        }
    }

    func test_resolve_nullByteOrTooLongPath_throwsInvalidPath() throws {
        // Given
        let workspace = DesktopWorkspace(root: try XCTUnwrap(root))

        // When / Then
        XCTAssertThrowsError(try workspace.resolve("a\0b")) { error in
            XCTAssertEqual(error as? DesktopWorkspaceError, .invalidPath)
        }
        let tooLong = String(repeating: "a", count: DesktopWorkspace.maxPathLength + 1)
        XCTAssertThrowsError(try workspace.resolve(tooLong)) { error in
            XCTAssertEqual(error as? DesktopWorkspaceError, .invalidPath)
        }
    }

    func test_fromSavedPath_missingOrNilPath_returnsNil() throws {
        // Given
        let missing = try XCTUnwrap(outside).appending(path: "missing")

        // When / Then
        XCTAssertNil(DesktopWorkspace.fromSavedPath(nil))
        XCTAssertNil(DesktopWorkspace.fromSavedPath("  "))
        XCTAssertNil(DesktopWorkspace.fromSavedPath(missing.path))
    }

    func test_fromSavedPath_fileInsteadOfFolder_returnsNil() throws {
        // Given
        let file = try XCTUnwrap(outside).appending(path: "file.txt")
        try Data("x".utf8).write(to: file)

        // When / Then
        XCTAssertNil(DesktopWorkspace.fromSavedPath(file.path))
    }

    func test_fromSavedPath_existingFolder_returnsWorkspaceAtThatFolder() throws {
        // Given / When
        let workspace = DesktopWorkspace.fromSavedPath(try XCTUnwrap(outside).path)

        // Then
        XCTAssertEqual(workspace?.root.path, try XCTUnwrap(outside).path)
    }
}

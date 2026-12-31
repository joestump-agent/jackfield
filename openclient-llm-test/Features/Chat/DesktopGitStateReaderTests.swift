//
//  DesktopGitStateReaderTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The reader's decisions on scripted git results. The shell runner smoke test runs it against real
/// repositories, because this bundle is hosted by the iOS app and cannot start a process.
@MainActor
final class DesktopGitStateReaderTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/project", isDirectory: true)

    func test_read_cleanBranch_hasNoChanges() async {
        let state = await read(["symbolic-ref": .exit(0, "main\n"), "config": .exit(1), "status": .exit(0)])

        XCTAssertEqual(state, DesktopGitState(branch: "main", hasUncommittedChanges: false))
    }

    func test_read_changedAndUntrackedFiles_hasChanges() async {
        for entry in ["1 .M N... 100644 100644 100644 a a file", "? new file", "u UU N... file"] {
            let state = await read(["symbolic-ref": .exit(0, "main"), "config": .exit(1), "status": .exit(0, entry)])

            XCTAssertEqual(state?.hasUncommittedChanges, true, entry)
        }
    }

    func test_read_warningInStatusOutput_isNotAChange() async {
        let state = await read([
            "symbolic-ref": .exit(0, "main"), "config": .exit(1),
            "status": .exit(0, "warning: could not open directory 'private/': Permission denied\n")
        ])

        XCTAssertEqual(state?.hasUncommittedChanges, false)
    }

    func test_read_detachedHead_hasNoBranch() async {
        let state = await read(["symbolic-ref": .exit(1), "config": .exit(1), "status": .exit(0)])

        XCTAssertEqual(state, DesktopGitState(branch: nil, hasUncommittedChanges: false))
    }

    func test_read_folderOutsideARepository_isNil() async {
        let state = await read(["symbolic-ref": .exit(128, "fatal: not a git repository\n")])

        XCTAssertNil(state)
    }

    func test_read_repositoryDefinesAFilter_neverRunsStatus() async {
        for scope in ["local", "worktree"] {
            // Given
            let runner = ScriptedGitRunner(results: [
                "symbolic-ref": .exit(0, "main"),
                "config": .exit(0, "global\tfilter.lfs.clean\n\(scope)\tfilter.x.clean\n"),
                "status": .exit(0)
            ])

            // When
            let state = await DesktopGitStateReader(runner: runner, executable: "/git").read(in: folder)

            // Then
            XCTAssertEqual(state, DesktopGitState(branch: "main", hasUncommittedChanges: nil), scope)
            let subcommands = await runner.subcommands
            XCTAssertEqual(subcommands, ["symbolic-ref", "config"], scope)
        }
    }

    func test_read_filtersFromTheUsersOwnConfiguration_readsTheStatus() async {
        let state = await read([
            "symbolic-ref": .exit(0, "main"), "config": .exit(0, "global\tfilter.lfs.clean\n"), "status": .exit(0)
        ])

        XCTAssertEqual(state?.hasUncommittedChanges, false)
    }

    func test_read_statusTimesOut_keepsTheBranch() async {
        let state = await read([
            "symbolic-ref": .exit(0, "main"), "config": .exit(1), "status": ShellCommandResult(didTimeOut: true)
        ])

        XCTAssertEqual(state, DesktopGitState(branch: "main", hasUncommittedChanges: nil))
    }

    func test_read_withoutGit_isNilAndRunsNothing() async {
        // Given
        let runner = ScriptedGitRunner(results: [:])

        // When
        let state = await DesktopGitStateReader(runner: runner, executable: nil).read(in: folder)

        // Then
        XCTAssertNil(state)
        let subcommands = await runner.subcommands
        XCTAssertEqual(subcommands, [])
    }

    private func read(_ results: [String: ShellCommandResult]) async -> DesktopGitState? {
        await DesktopGitStateReader(runner: ScriptedGitRunner(results: results), executable: "/git").read(in: folder)
    }
}

/// Answers each git subcommand with a prepared result, and fails one that has none.
private actor ScriptedGitRunner: ShellCommandRunning {
    private(set) var subcommands: [String] = []
    private let results: [String: ShellCommandResult]

    init(results: [String: ShellCommandResult]) {
        self.results = results
    }

    func run(_ command: ShellCommand) async throws -> ShellCommandResult {
        guard let subcommand = command.arguments.first(where: { ["symbolic-ref", "config", "status"].contains($0) }),
              let result = results[subcommand] else { throw ShellCommandError.unavailable }
        subcommands.append(subcommand)
        return result
    }
}

private extension ShellCommandResult {
    nonisolated static func exit(_ code: Int32, _ output: String = "") -> ShellCommandResult {
        ShellCommandResult(exitCode: code, output: output)
    }
}

//
//  DesktopGitState.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// What git says about an attached folder: the branch, and whether files have uncommitted changes.
nonisolated struct DesktopGitState: Sendable, Equatable {
    /// The branch name, or nil when no branch is checked out.
    let branch: String?
    /// Nil when git was not asked or did not answer in time.
    let hasUncommittedChanges: Bool?
}

/// Reads a `DesktopGitState` by running git, without the user's approval, so nothing in the folder may
/// choose what runs. A repository's own configuration can name programs that `git status` starts: a
/// file system monitor, content filters, and a transport that fetches missing objects. The first and
/// the last are turned off, and a repository that defines its own filters gets no status at all. Git
/// LFS extensions count as filters: the user's own LFS filter runs the programs a repository names there.
nonisolated struct DesktopGitStateReader: Sendable {
    /// Installed copies of git. `/usr/bin/git` is left out: without the developer tools it is a stub
    /// that opens an installation dialog.
    static let executablePaths = [
        "/var/db/xcode_select_link/usr/bin/git",
        "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
        "/opt/homebrew/bin/git",
        "/usr/local/bin/git"
    ]

    private static let environment = ["GIT_NO_LAZY_FETCH=1", "GIT_OPTIONAL_LOCKS=0"]
    private static let safeConfiguration = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"]
    /// Each command's limit, so a very large repository delays a turn only briefly.
    private static let timeout = Duration.seconds(2)
    private static let outputLimitBytes = 65_536

    let runner: any ShellCommandRunning
    let executable: String?

    init(
        runner: any ShellCommandRunning = DesktopShellCommandRunner.default,
        executable: String? = executablePaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    ) {
        self.runner = runner
        self.executable = executable
    }

    /// The folder's git state, or nil when it is not in a repository or git is not installed.
    func read(in folder: URL) async -> DesktopGitState? {
        guard let head = await run(["symbolic-ref", "--short", "-q", "HEAD"], in: folder) else { return nil }
        let branch: String?
        switch head.exitCode {
        case 0: branch = head.output.split(whereSeparator: \.isNewline).last.map(String.init)
        case 1: branch = nil
        default: return nil
        }
        return DesktopGitState(branch: branch, hasUncommittedChanges: await hasUncommittedChanges(in: folder))
    }

    // MARK: - Private

    private func hasUncommittedChanges(in folder: URL) async -> Bool? {
        guard await definesNoFilters(folder) else { return nil }
        let arguments = [
            "status", "--porcelain=v2", "--untracked-files=normal", "--ignore-submodules=dirty", "--no-renames"
        ]
        guard let status = await run(arguments, in: folder), status.exitCode == 0 else { return nil }
        // The output also carries git's warnings, so only lines that describe an entry count.
        return status.output.split(whereSeparator: \.isNewline).contains { line in
            ["1 ", "2 ", "u ", "? "].contains { line.hasPrefix($0) }
        }
    }

    /// Whether every content filter comes from the user's own configuration, not the repository's.
    private func definesNoFilters(_ folder: URL) async -> Bool {
        let arguments = ["config", "--show-scope", "--name-only", "--get-regexp", #"^(filter|lfs\.extension)\."#]
        guard let filters = await run(arguments, in: folder), filters.truncatedOutputBytes == 0 else { return false }
        switch filters.exitCode {
        case 0:
            return filters.output.split(whereSeparator: \.isNewline).allSatisfy { line in
                line.hasPrefix("system\t") || line.hasPrefix("global\t")
            }
        case 1: return true
        default: return false
        }
    }

    private func run(_ arguments: [String], in folder: URL) async -> ShellCommandResult? {
        guard let executable else { return nil }
        let result = try? await runner.run(ShellCommand(
            executable: "/usr/bin/env",
            arguments: Self.environment + [executable] + Self.safeConfiguration + arguments,
            currentDirectoryURL: folder,
            timeout: Self.timeout,
            outputLimitBytes: Self.outputLimitBytes
        ))
        guard let result, !result.didTimeOut else { return nil }
        return result
    }
}

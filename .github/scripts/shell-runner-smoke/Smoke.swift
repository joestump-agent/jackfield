//
//  Smoke.swift
//  jackfield
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

// Runs real, short commands through ProcessShellCommandRunner, and DesktopGitStateReader against real
// repositories. CI compiles this file together with ProcessShellCommandRunner.swift,
// ShellCommand.swift and DesktopGitState.swift and runs the result, because the unit test bundle has
// no macOS host and never compiles the runner. The exit status is the verdict.

import Foundation

@main
struct ShellRunnerSmoke {
    static let runner = ProcessShellCommandRunner()
    static let fileManager = FileManager.default
    static var folder = fileManager.temporaryDirectory

    static func main() async {
        folder = folder.appending(path: "shell-runner-smoke-" + UUID().uuidString)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            var failures = 0
            for check in checks {
                do {
                    let started = ContinuousClock.now
                    try await check.body()
                    print("ok \(check.name) (\(ContinuousClock.now - started))")
                } catch {
                    failures += 1
                    print("FAILED \(check.name): \(error)")
                }
            }
            try? fileManager.removeItem(at: folder)
            if failures > 0 {
                print("\(failures) check(s) failed")
                exit(1)
            }
            print("\(checks.count) checks passed")
        } catch {
            print("FAILED to prepare the temporary folder: \(error)")
            exit(1)
        }
    }

    static var checks: [(name: String, body: () async throws -> Void)] {
        [
            ("exit code and interleaved output", exitCodeAndOutput),
            ("non-zero exit is a result", nonZeroExit),
            ("timeout ends a SIGTERM-ignoring tree", timeoutEndsTermIgnoringTree),
            ("timeout ends background children", timeoutEndsBackgroundChildren),
            ("background child holding the pipe does not wait for the timeout", backgroundChildHoldingPipe),
            ("output over the limit is counted", outputOverTheLimit),
            ("cancellation ends the process and throws", cancellationEndsProcess),
            ("a command that closes its output runs until it exits", closedOutputRunsToExit),
            ("a command that closes its output is timed out at its deadline", closedOutputTimesOut),
            ("git state follows the branch and the changes", gitStateOfRepository),
            ("a folder outside a repository has no git state", gitStateOutsideRepository),
            ("git state runs no program a repository names", gitStateRunsNothing),
            ("a repository with an LFS extension gets no status", gitStateSkipsLFSExtension)
        ]
    }

    static func shell(_ script: String, timeout: Int = 30, outputLimitBytes: Int = 1_048_576) -> ShellCommand {
        ShellCommand(
            executable: "/bin/zsh",
            arguments: ["-c", script],
            currentDirectoryURL: folder,
            timeout: .seconds(timeout),
            outputLimitBytes: outputLimitBytes
        )
    }

    struct CheckFailure: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) {
            self.description = description
        }
    }

    static func expect(_ condition: Bool, _ message: String) throws {
        guard condition else {
            throw CheckFailure(message)
        }
    }

    /// No process whose command line carries `marker` is running once the call has returned.
    static func expectNothingRunning(_ marker: String) async throws {
        for _ in 0..<200 {
            let pgrep = Process()
            pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            pgrep.arguments = ["-f", marker]
            let pipe = Pipe()
            pgrep.standardOutput = pipe
            pgrep.standardError = FileHandle.nullDevice
            try pgrep.run()
            pgrep.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            // pgrep carries the marker in its own arguments, so one match is its own line.
            if output.split(separator: "\n").count <= 1 {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CheckFailure("A process matching \(marker) is still running")
    }

    static func exitCodeAndOutput() async throws {
        let result = try await runner.run(shell("printf 'hello\\n'; printf 'warn' >&2"))
        try expect(result.exitCode == 0, "exit code \(String(describing: result.exitCode))")
        try expect(result.terminationSignal == nil, "signal \(String(describing: result.terminationSignal))")
        try expect(result.output == "hello\nwarn", "output \(result.output.debugDescription)")
        try expect(!result.didTimeOut, "reported a timeout")
    }

    static func nonZeroExit() async throws {
        let result = try await runner.run(shell("echo oops; exit 3"))
        try expect(result.exitCode == 3, "exit code \(String(describing: result.exitCode))")
        try expect(result.output == "oops\n", "output \(result.output.debugDescription)")
    }

    static func timeoutEndsTermIgnoringTree() async throws {
        // `trap '' TERM` is inherited by sleep, so SIGTERM cannot end either process.
        let marker = "shell-runner-smoke-" + UUID().uuidString
        let started = ContinuousClock.now
        let result = try await runner.run(shell("trap '' TERM; sleep 300 # \(marker)", timeout: 1))
        try expect(result.didTimeOut, "not reported as a timeout")
        try expect(ContinuousClock.now - started < .seconds(10), "took too long")
        try await expectNothingRunning(marker)
    }

    static func timeoutEndsBackgroundChildren() async throws {
        let marker = "shell-runner-smoke-" + UUID().uuidString
        let result = try await runner.run(
            shell("sleep 300 & echo started; sleep 300; echo never # \(marker)", timeout: 1)
        )
        try expect(result.didTimeOut, "not reported as a timeout")
        try expect(result.output.contains("started"), "missing output before the timeout")
        try expect(!result.output.contains("never"), "ran past the timeout")
        try await expectNothingRunning(marker)
    }

    static func backgroundChildHoldingPipe() async throws {
        let started = ContinuousClock.now
        let result = try await runner.run(shell("sleep 30 & echo done", timeout: 20))
        try expect(result.exitCode == 0, "exit code \(String(describing: result.exitCode))")
        try expect(!result.didTimeOut, "reported a timeout")
        try expect(result.output == "done\n", "output \(result.output.debugDescription)")
        try expect(ContinuousClock.now - started < .seconds(10), "waited for the background child")
    }

    static func closedOutputRunsToExit() async throws {
        let started = ContinuousClock.now
        let result = try await runner.run(shell("exec >/dev/null 2>&1; sleep 2; exit 7", timeout: 30))
        try expect(result.exitCode == 7, "exit code \(String(describing: result.exitCode))")
        try expect(result.terminationSignal == nil, "signal \(String(describing: result.terminationSignal))")
        try expect(!result.didTimeOut, "reported a timeout")
        try expect(ContinuousClock.now - started >= .seconds(2), "ended before the command did")
    }

    static func closedOutputTimesOut() async throws {
        let started = ContinuousClock.now
        let result = try await runner.run(shell("exec >/dev/null 2>&1; sleep 300", timeout: 1))
        try expect(result.didTimeOut, "not reported as a timeout")
        try expect(result.exitCode == nil, "exit code \(String(describing: result.exitCode))")
        try expect(ContinuousClock.now - started < .seconds(10), "took too long")
    }

    static func outputOverTheLimit() async throws {
        let result = try await runner.run(shell("head -c 1500000 /dev/zero | tr '\\0' 'a'"))
        try expect(result.exitCode == 0, "exit code \(String(describing: result.exitCode))")
        try expect(result.output.utf8.count == 1_048_576, "kept \(result.output.utf8.count) bytes")
        try expect(result.truncatedOutputBytes == 1_500_000 - 1_048_576, "counted \(result.truncatedOutputBytes)")
    }

    static func cancellationEndsProcess() async throws {
        let marker = "shell-runner-smoke-" + UUID().uuidString
        let markerFile = folder.appending(path: "started")
        let task = Task { try await runner.run(shell("touch '\(markerFile.path)'; sleep 300 # \(marker)")) }
        for _ in 0..<200 where !fileManager.fileExists(atPath: markerFile.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        try expect(fileManager.fileExists(atPath: markerFile.path), "the command never started")
        task.cancel()
        do {
            _ = try await task.value
            throw CheckFailure("the cancelled call returned a result")
        } catch is CancellationError {
        }
        try await expectNothingRunning(marker)
    }
}

// MARK: - Git state

extension ShellRunnerSmoke {
    static let gitReader = DesktopGitStateReader(runner: runner)

    /// Runs a script in a new folder, with `git` as the copy the reader found.
    static func makeRepository(_ script: String) async throws -> URL {
        guard let git = gitReader.executable else { throw CheckFailure("git is not installed") }
        let repository = folder.appending(path: "repository-" + UUID().uuidString)
        try fileManager.createDirectory(at: repository, withIntermediateDirectories: true)
        try await run(script, git: git, in: repository)
        return repository
    }

    static func run(_ script: String, git: String, in repository: URL) async throws {
        let setup = "set -e; git() { '\(git)' -c user.name=Smoke -c user.email=smoke@example.com \"$@\"; }\n"
        let result = try await runner.run(ShellCommand(
            executable: "/bin/zsh", arguments: ["-c", setup + script], currentDirectoryURL: repository,
            timeout: .seconds(30)
        ))
        try expect(result.exitCode == 0, "setup failed: \(result.output)")
    }

    static func expectState(_ branch: String?, _ changes: Bool?, in repository: URL) async throws {
        let state = await gitReader.read(in: repository)
        try expect(
            state == DesktopGitState(branch: branch, hasUncommittedChanges: changes),
            "expected \(String(describing: branch)), \(String(describing: changes)); got \(String(describing: state))"
        )
    }

    static func gitStateOfRepository() async throws {
        let repository = try await makeRepository("git init -q -b trunk .")
        guard let git = gitReader.executable else { return }
        try await expectState("trunk", false, in: repository)
        try await run("echo one > file; mkdir nested", git: git, in: repository)
        try await expectState("trunk", true, in: repository)
        try await run("git add file; git commit -qm one", git: git, in: repository)
        try await expectState("trunk", false, in: repository.appending(path: "nested"))
        try await run("git checkout -qb feat/two; echo two > file", git: git, in: repository)
        try await expectState("feat/two", true, in: repository)
        try await run("git checkout -q -f --detach", git: git, in: repository)
        try await expectState(nil, false, in: repository)
    }

    static func gitStateOutsideRepository() async throws {
        let plain = folder.appending(path: "plain")
        try fileManager.createDirectory(at: plain, withIntermediateDirectories: true)
        let state = await gitReader.read(in: plain)
        try expect(state == nil, "got \(String(describing: state))")
    }

    /// Plain `git status` has to run the program first, or the check would prove nothing.
    static func gitStateRunsNothing() async throws {
        guard let git = gitReader.executable else { throw CheckFailure("git is not installed") }
        let commit = "git init -q -b trunk .; echo one > file; git add file; git commit -qm one\n"
        // The same size and a new time, so git has to read the file to compare it.
        let touch = "echo two > file; touch -t 203001010000 file\n"
        let monitor = try await makeRepository(
            commit + "git config core.fsmonitor \"touch '$PWD/.git/ran'; false\"\n" + touch
        )
        let filter = try await makeRepository(
            commit + "git config filter.x.clean \"touch '$PWD/.git/ran'; cat\"\n"
                + "echo 'file filter=x' > .git/info/attributes\n" + touch
        )
        for (repository, changes) in [(monitor, true), (filter, nil)] as [(URL, Bool?)] {
            let ran = repository.appending(path: ".git/ran")
            try await run("git status > /dev/null 2>&1", git: git, in: repository)
            try expect(fileManager.fileExists(atPath: ran.path), "plain git status did not run the program")
            try fileManager.removeItem(at: ran)
            try await run("touch -t 203101010000 file", git: git, in: repository)
            try await expectState("trunk", changes, in: repository)
            try expect(!fileManager.fileExists(atPath: ran.path), "the reader ran the repository's program")
        }
    }

    /// Git LFS need not be installed: only the repository's configuration decides this.
    static func gitStateSkipsLFSExtension() async throws {
        let repository = try await makeRepository(
            "git init -q -b trunk .; git config lfs.extension.x.clean 'touch ran'"
        )
        try await expectState("trunk", nil, in: repository)
    }
}

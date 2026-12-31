//
//  Smoke.swift
//  jackfield
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

// Runs real, short commands through ProcessShellCommandRunner. CI compiles this file together
// with ProcessShellCommandRunner.swift and ShellCommand.swift and runs the result, because the
// unit test bundle has no macOS host and never compiles the runner. The exit status is the verdict.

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
            ("a command that closes its output is timed out at its deadline", closedOutputTimesOut)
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

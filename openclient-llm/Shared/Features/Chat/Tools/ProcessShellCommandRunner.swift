//
//  ProcessShellCommandRunner.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

#if os(macOS)
import Foundation
import Synchronization

/// Runs a `ShellCommand` with `Process`, capturing stdout and stderr as one interleaved stream of
/// at most `outputLimitBytes` bytes. The timeout and the caller's cancellation both end the process.
nonisolated final class ProcessShellCommandRunner: ShellCommandRunning {
    func run(_ command: ShellCommand) async throws -> ShellCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        process.currentDirectoryURL = command.currentDirectoryURL
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let watcher = ProcessExitWatcher()
        process.terminationHandler = { finished in
            let status = ProcessExitStatus(
                exitCode: finished.terminationReason == .exit ? finished.terminationStatus : nil,
                terminationSignal: finished.terminationReason == .uncaughtSignal ? finished.terminationStatus : nil
            )
            watcher.record(status)
        }
        do {
            try process.run()
        } catch {
            throw ShellCommandError.failedToStart(error.localizedDescription)
        }
        // Foundation closes the parent's copy of the write end once the child has it, so the read
        // end reports end of file when the child and every process inheriting the pipe are gone.
        let fileDescriptor = pipe.fileHandleForReading.fileDescriptor
        let processIdentifier = process.processIdentifier
        return try await withTaskCancellationHandler {
            let (capture, didTimeOut) = try await Self.captureOutput(
                fileDescriptor: fileDescriptor,
                timeout: command.timeout,
                outputLimitBytes: command.outputLimitBytes
            )
            let status = await Self.finish(
                processIdentifier: processIdentifier,
                didTimeOut: didTimeOut,
                watcher: watcher
            )
            pipe.fileHandleForReading.closeFile()
            try Task.checkCancellation()
            return ShellCommandResult(
                exitCode: status?.exitCode,
                terminationSignal: status?.terminationSignal,
                output: capture.text,
                didTimeOut: didTimeOut,
                truncatedOutputBytes: capture.droppedBytes
            )
        } onCancel: {
            _ = Darwin.kill(processIdentifier, SIGTERM)
        }
    }

    // MARK: - Output

    private enum Step: Sendable {
        case outputClosed(OutputCapture)
        case timedOut

        var capture: OutputCapture? {
            switch self {
            case .outputClosed(let capture): capture
            case .timedOut: nil
            }
        }

        var isTimedOut: Bool {
            switch self {
            case .outputClosed: false
            case .timedOut: true
            }
        }
    }

    /// Reads the output pipe until end of file or the timeout, whichever comes first. The reader
    /// polls a non-blocking descriptor so it stops promptly when the timeout task wins the race.
    private static func captureOutput(
        fileDescriptor: Int32,
        timeout: Duration,
        outputLimitBytes: Int
    ) async throws -> (capture: OutputCapture, didTimeOut: Bool) {
        _ = fcntl(fileDescriptor, F_SETFL, fcntl(fileDescriptor, F_GETFL) | O_NONBLOCK)
        return try await withThrowingTaskGroup(of: Step.self) { group in
            group.addTask { .outputClosed(await readOutput(fileDescriptor, outputLimitBytes: outputLimitBytes)) }
            group.addTask {
                try await Task.sleep(for: timeout)
                return .timedOut
            }
            let first = try await group.next()
            let steps = try await remainingSteps(of: &group, after: first)
            return (
                steps.compactMap(\.capture).first ?? OutputCapture(outputLimitBytes: outputLimitBytes),
                steps.contains { $0.isTimedOut }
            )
        }
    }

    /// Cancels the losing task once the first has finished, then collects the rest.
    private static func remainingSteps(
        of group: inout ThrowingTaskGroup<Step, Error>, after first: Step?
    ) async throws -> [Step] {
        group.cancelAll()
        var steps: [Step] = []
        if let first {
            steps.append(first)
        }
        for try await step in group {
            steps.append(step)
        }
        return steps
    }

    private static func readOutput(_ fileDescriptor: Int32, outputLimitBytes: Int) async -> OutputCapture {
        var capture = OutputCapture(outputLimitBytes: outputLimitBytes)
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while !Task.isCancelled {
            let count = Darwin.read(fileDescriptor, &buffer, buffer.count)
            if count > 0 {
                capture.append(contentsOf: buffer[0..<count])
            } else if count == 0 {
                break
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                try? await Task.sleep(for: .milliseconds(10))
            } else if errno != EINTR {
                break
            }
        }
        return capture
    }

    // MARK: - Termination

    /// Waits for the process to exit. A process that was signalled is given `gracePeriod` to end
    /// before it is killed, so a command that ignores SIGTERM cannot outlive its timeout.
    private static func finish(
        processIdentifier: Int32,
        didTimeOut: Bool,
        watcher: ProcessExitWatcher
    ) async -> ProcessExitStatus? {
        if didTimeOut {
            _ = Darwin.kill(processIdentifier, SIGTERM)
        }
        if let status = await watcher.status(within: didTimeOut ? gracePeriod : exitWaitPeriod) {
            return status
        }
        _ = Darwin.kill(processIdentifier, SIGTERM)
        if let status = await watcher.status(within: gracePeriod) {
            return status
        }
        _ = Darwin.kill(processIdentifier, SIGKILL)
        return await watcher.status(within: gracePeriod)
    }

    private static let gracePeriod = Duration.seconds(2)
    private static let exitWaitPeriod = Duration.seconds(5)
}

// MARK: - Supporting types

nonisolated struct ProcessExitStatus: Sendable {
    let exitCode: Int32?
    let terminationSignal: Int32?
}

/// Receives the process's exit status from `terminationHandler`, which runs on one of the
/// system's threads, and lets one caller wait for it for a bounded time.
private nonisolated final class ProcessExitWatcher: Sendable {
    private struct State: Sendable {
        var status: ProcessExitStatus?
        var waiters: [CheckedContinuation<ProcessExitStatus?, Never>] = []
    }

    private let state = Mutex(State())

    func record(_ status: ProcessExitStatus) {
        let waiters = state.withLock { current in
            current.status = status
            let pending = current.waiters
            current.waiters = []
            return pending
        }
        waiters.forEach { $0.resume(returning: status) }
    }

    /// The recorded status, or nil when the process has not exited within `duration`.
    func status(within duration: Duration) async -> ProcessExitStatus? {
        if let status = state.withLock(\.status) {
            return status
        }
        return await withTaskGroup(of: ProcessExitStatus?.self) { group in
            group.addTask { await self.waitForStatus() }
            group.addTask {
                try? await Task.sleep(for: duration)
                return nil
            }
            let status = await group.next() ?? nil
            group.cancelAll()
            return status
        }
    }

    /// Each waiter is resumed exactly once: `record` and cancellation both take the waiters out of
    /// `state` under the lock before resuming them.
    private func waitForStatus() async -> ProcessExitStatus? {
        return await withTaskCancellationHandler {
            let result: ProcessExitStatus? = await withCheckedContinuation { continuation in
                state.withLock { current in
                    if let status = current.status {
                        continuation.resume(returning: status)
                    } else if Task.isCancelled {
                        continuation.resume(returning: nil)
                    } else {
                        current.waiters.append(continuation)
                    }
                }
            }
            return result
        } onCancel: {
            let waiters = state.withLock { current in
                let pending = current.waiters
                current.waiters = []
                return pending
            }
            waiters.forEach { $0.resume(returning: nil) }
        }
    }
}

/// The output read so far. It never holds more than `outputLimitBytes` bytes and only counts what
/// the process wrote beyond that.
private nonisolated struct OutputCapture: Sendable {
    private(set) var data = Data()
    private(set) var droppedBytes = 0
    let outputLimitBytes: Int

    init(outputLimitBytes: Int) {
        self.outputLimitBytes = outputLimitBytes
    }

    /// Invalid UTF-8 bytes are replaced, so output never fails to decode.
    var text: String {
        .init(decoding: data, as: UTF8.self)
    }

    mutating func append(contentsOf bytes: ArraySlice<UInt8>) {
        let kept = min(max(outputLimitBytes - data.count, 0), bytes.count)
        data.append(contentsOf: bytes.prefix(kept))
        droppedBytes += bytes.count - kept
    }
}
#endif

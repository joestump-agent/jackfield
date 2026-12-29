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
/// at most `outputLimitBytes` bytes. The timeout and the caller's cancellation both end the
/// command's whole process tree, with SIGTERM first and SIGKILL after a grace period.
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
            watcher.record(ProcessExitStatus(
                exitCode: finished.terminationReason == .exit ? finished.terminationStatus : nil,
                terminationSignal: finished.terminationReason == .uncaughtSignal ? finished.terminationStatus : nil
            ))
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
        defer { pipe.fileHandleForReading.closeFile() }
        let deadline = ContinuousClock.now + command.timeout
        let outcome = await withTaskCancellationHandler {
            await Self.captureOutput(
                fileDescriptor: fileDescriptor,
                processIdentifier: processIdentifier,
                timeout: command.timeout,
                outputLimitBytes: command.outputLimitBytes,
                watcher: watcher
            )
        } onCancel: {
            Self.signalTree(processIdentifier, SIGTERM, unlessExited: watcher)
        }
        var didTimeOut = outcome.didTimeOut
        let status = await Self.finish(
            processIdentifier: processIdentifier,
            terminate: didTimeOut || Task.isCancelled,
            deadline: deadline,
            watcher: watcher,
            didTimeOut: &didTimeOut
        )
        try Task.checkCancellation()
        return ShellCommandResult(
            exitCode: status?.exitCode,
            terminationSignal: status?.terminationSignal,
            output: outcome.capture.text,
            didTimeOut: didTimeOut,
            truncatedOutputBytes: outcome.capture.droppedBytes
        )
    }

    // MARK: - Output

    private enum Step: Sendable {
        case outputClosed(OutputCapture)
        case exited
        /// The shell exited and the output pipe stayed open for `drainPeriod` afterwards, so a
        /// background child holds it and the captured output is what there is.
        case drained
        case timedOut
        /// A child stopped because the group was ended by another step, which says nothing about the
        /// command.
        case ignored

        var capture: OutputCapture? {
            switch self {
            case .outputClosed(let capture): capture
            default: nil
            }
        }

        var isTimedOut: Bool {
            switch self {
            case .timedOut: true
            default: false
            }
        }
    }

    private struct Outcome: Sendable {
        let capture: OutputCapture
        let didTimeOut: Bool
    }

    /// Reads the output pipe until end of file, the timeout, or the caller's cancellation. The
    /// shell's exit ends the read too, after a short drain for output still in flight, so a
    /// command that leaves a background child holding the pipe does not wait for the timeout.
    /// Ending the pipe early is not the end of the command: a shell that closed its output keeps
    /// running until it exits or the deadline passes.
    private static func captureOutput(
        fileDescriptor: Int32,
        processIdentifier: Int32,
        timeout: Duration,
        outputLimitBytes: Int,
        watcher: ProcessExitWatcher
    ) async -> Outcome {
        _ = fcntl(fileDescriptor, F_SETFL, fcntl(fileDescriptor, F_GETFL) | O_NONBLOCK)
        let deadline = ContinuousClock.now + timeout
        return await withTaskGroup(of: Step.self) { group in
            group.addTask { .outputClosed(await readOutput(fileDescriptor, outputLimitBytes: outputLimitBytes)) }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return ContinuousClock.now >= deadline ? .timedOut : .ignored
            }
            group.addTask { await watcher.statusOnExit() == nil ? .ignored : .exited }
            var steps: [Step] = []
            for await step in group {
                steps.append(step)
                switch step {
                case .outputClosed, .drained, .ignored:
                    group.cancelAll()
                case .exited:
                    group.addTask {
                        try? await Task.sleep(for: drainPeriod)
                        return .drained
                    }
                case .timedOut:
                    signalTree(processIdentifier, SIGTERM, unlessExited: watcher)
                    group.cancelAll()
                }
            }
            return Outcome(
                capture: steps.compactMap(\.capture).first ?? OutputCapture(outputLimitBytes: outputLimitBytes),
                didTimeOut: steps.contains { $0.isTimedOut }
            )
        }
    }

    /// The reader polls a non-blocking descriptor so it stops promptly when it is cancelled.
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

    /// Waits for the shell to exit, until `deadline` when the command was not ended early. A command
    /// that met its timeout or was cancelled is sent SIGTERM and then SIGKILL if it ignores that, so
    /// a command cannot outlive the call; one that reaches the deadline while still running is
    /// reported as timed out.
    private static func finish(
        processIdentifier: Int32,
        terminate: Bool,
        deadline: ContinuousClock.Instant,
        watcher: ProcessExitWatcher,
        didTimeOut: inout Bool
    ) async -> ProcessExitStatus? {
        if !terminate {
            if let status = await watcher.status(within: deadline - ContinuousClock.now) {
                return status
            }
            guard !Task.isCancelled else { return nil }
            didTimeOut = true
        }
        signalTree(processIdentifier, SIGTERM, unlessExited: watcher)
        if let status = await watcher.status(within: gracePeriod) {
            return status
        }
        signalTree(processIdentifier, SIGKILL, unlessExited: watcher)
        return await watcher.status(within: gracePeriod)
    }

    /// `Process` starts the shell as the leader of its own process group, and the processes it
    /// started inherit that group, so the whole tree is signalled by walking the shell's
    /// descendants first, while the shell still has them. Nothing is sent once the shell has
    /// exited and its pid may be reused.
    fileprivate static func signalTree(_ processIdentifier: Int32, _ signal: Int32, unlessExited watcher: ProcessExitWatcher) {
        guard watcher.recordedStatus == nil else { return }
        var descendants: [Int32] = []
        collectDescendants(of: processIdentifier, depth: 0, into: &descendants)
        for descendant in descendants {
            _ = Darwin.kill(descendant, signal)
        }
        _ = Darwin.kill(processIdentifier, signal)
    }

    private static func collectDescendants(of processIdentifier: Int32, depth: Int, into pids: inout [Int32]) {
        guard depth < maximumTreeDepth else { return }
        var buffer = [pid_t](repeating: 0, count: 256)
        let count = proc_listchildpids(processIdentifier, &buffer, Int32(MemoryLayout<pid_t>.size * buffer.count))
        guard count > 0 else { return }
        for child in buffer.prefix(Int(count)) where child > 0 {
            pids.append(child)
            collectDescendants(of: child, depth: depth + 1, into: &pids)
        }
    }

    private static let drainPeriod = Duration.seconds(2)
    private static let gracePeriod = Duration.seconds(2)
    private static let maximumTreeDepth = 64
}

// MARK: - Supporting types

nonisolated struct ProcessExitStatus: Sendable {
    let exitCode: Int32?
    let terminationSignal: Int32?
}

/// Receives the process's exit status from `terminationHandler`, which runs on one of the
/// system's threads, and lets callers wait for it. A bounded wait is timed with a dispatch timer
/// rather than a task sleep, so it keeps its full length while the waiting task is cancelled and
/// a SIGTERM still gets its grace period.
private nonisolated final class ProcessExitWatcher: Sendable {
    private struct State: Sendable {
        var status: ProcessExitStatus?
        var waiters: [Int: CheckedContinuation<ProcessExitStatus?, Never>] = [:]
        var nextWaiterID = 0
    }

    private let state = Mutex(State())

    func record(_ status: ProcessExitStatus) {
        let waiters = state.withLock { current in
            current.status = status
            let pending = current.waiters.values
            current.waiters = [:]
            return pending
        }
        waiters.forEach { $0.resume(returning: status) }
    }

    var recordedStatus: ProcessExitStatus? {
        state.withLock(\.status)
    }

    /// The recorded status, or nil when the process has not exited within `duration`.
    func status(within duration: Duration) async -> ProcessExitStatus? {
        if let status = recordedStatus {
            return status
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<ProcessExitStatus?, Never>) in
            let waiterID: Int? = state.withLock { current in
                if let status = current.status {
                    continuation.resume(returning: status)
                    return nil
                }
                current.nextWaiterID += 1
                current.waiters[current.nextWaiterID] = continuation
                return current.nextWaiterID
            }
            guard let waiterID else { return }
            let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [self] in
                resumeWaiter(waiterID, returning: nil)
            }
        }
    }

    /// The recorded status once the process exits, or nil when the waiting task is cancelled first.
    func statusOnExit() async -> ProcessExitStatus? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                state.withLock { current in
                    if let status = current.status {
                        continuation.resume(returning: status)
                    } else {
                        current.nextWaiterID += 1
                        current.waiters[current.nextWaiterID] = continuation
                    }
                }
            }
        } onCancel: {
            let waiters = state.withLock { current in
                let pending = current.waiters.values
                current.waiters = [:]
                return pending
            }
            waiters.forEach { $0.resume(returning: nil) }
        }
    }

    /// Each waiter is resumed exactly once: `record`, the timer and cancellation each take the
    /// waiter out of `state` under the lock before resuming it.
    private func resumeWaiter(_ waiterID: Int, returning status: ProcessExitStatus?) {
        let waiter = state.withLock { current in
            defer { current.waiters[waiterID] = nil }
            return current.waiters[waiterID]
        }
        waiter?.resume(returning: status)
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

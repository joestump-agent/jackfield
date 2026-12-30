//
//  ShellCommand.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// A process to run: the executable, its arguments, where to run it, and how long and how much
/// output to accept.
nonisolated struct ShellCommand: Sendable {
    let executable: String
    let arguments: [String]
    let currentDirectoryURL: URL?
    let timeout: Duration
    let outputLimitBytes: Int

    init(
        executable: String,
        arguments: [String] = [],
        currentDirectoryURL: URL? = nil,
        timeout: Duration = .seconds(120),
        outputLimitBytes: Int = 1_048_576
    ) {
        self.executable = executable
        self.arguments = arguments
        self.currentDirectoryURL = currentDirectoryURL
        self.timeout = timeout
        self.outputLimitBytes = outputLimitBytes
    }
}

// MARK: - ShellCommandResult

/// How a `ShellCommand` ended. `exitCode` is set when the process exited by itself and
/// `terminationSignal` is set when a signal ended it; `output` interleaves stdout and stderr.
nonisolated struct ShellCommandResult: Sendable {
    let exitCode: Int32?
    let terminationSignal: Int32?
    let output: String
    let didTimeOut: Bool
    let truncatedOutputBytes: Int

    init(
        exitCode: Int32? = nil,
        terminationSignal: Int32? = nil,
        output: String = "",
        didTimeOut: Bool = false,
        truncatedOutputBytes: Int = 0
    ) {
        self.exitCode = exitCode
        self.terminationSignal = terminationSignal
        self.output = output
        self.didTimeOut = didTimeOut
        self.truncatedOutputBytes = truncatedOutputBytes
    }
}

// MARK: - ShellCommandRunning

/// Runs a `ShellCommand` to completion, its timeout, or the caller's cancellation.
nonisolated protocol ShellCommandRunning: Sendable {
    func run(_ command: ShellCommand) async throws -> ShellCommandResult
}

nonisolated enum ShellCommandError: LocalizedError {
    /// `reason` is the system's description of why the process could not start.
    case failedToStart(String)
    case unavailable

    var errorDescription: String? {
        switch self {
        case .failedToStart(let reason):
            "The command could not be started. \(reason)"
        case .unavailable:
            "Shell commands are not available on this device."
        }
    }
}

// MARK: - DesktopShellCommandRunner

/// The runner coding tools use. Only macOS can start processes.
nonisolated enum DesktopShellCommandRunner {
    static var `default`: any ShellCommandRunning {
        #if os(macOS)
        ProcessShellCommandRunner()
        #else
        UnavailableShellCommandRunner()
        #endif
    }
}

private nonisolated struct UnavailableShellCommandRunner: ShellCommandRunning {
    func run(_ command: ShellCommand) async throws -> ShellCommandResult {
        throw ShellCommandError.unavailable
    }
}

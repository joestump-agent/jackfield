//
//  DesktopWorkspaceEnvironment.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The facts a coding turn would otherwise spend its first calls finding out: where it works, on what
/// system and shell, on which date, and on which git branch.
nonisolated struct DesktopWorkspaceEnvironment: Sendable, Equatable {
    private static let maximumBranchLength = 200

    let workingDirectory: String
    let operatingSystem: String
    let architecture: String
    let shell: String
    let date: String
    let timeZone: String
    var git: DesktopGitState?

    static func current(
        workingDirectory: String,
        git: DesktopGitState? = nil,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> DesktopWorkspaceEnvironment {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return DesktopWorkspaceEnvironment(
            workingDirectory: workingDirectory,
            operatingSystem: "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            architecture: currentArchitecture,
            shell: BashTool.shellPath,
            date: now.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()),
            timeZone: timeZone.identifier,
            git: git
        )
    }

    /// The block the model reads. The date carries no time, so the block stays the same from one turn to
    /// the next unless something in it changed.
    var prompt: String {
        var lines = [
            "Environment when this turn started:",
            "- Working directory: \(workingDirectory)",
            "- Operating system: \(operatingSystem) (\(architecture))",
            "- Shell: \(shell)",
            "- Date: \(date) (\(timeZone))"
        ]
        if let git {
            lines.append("- Git: \(Self.description(of: git))")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private static var currentArchitecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }

    /// A branch name comes from the repository, so it is kept to one bounded line.
    private static func description(of git: DesktopGitState) -> String {
        let branch = git.branch.map {
            "branch " + MCPDisplayText.sanitize($0, fallback: "unknown", maximumLength: maximumBranchLength)
        } ?? "no branch checked out (detached HEAD)"
        return switch git.hasUncommittedChanges {
        case true?: branch + ", with uncommitted changes"
        case false?: branch + ", no uncommitted changes"
        case nil: branch
        }
    }
}

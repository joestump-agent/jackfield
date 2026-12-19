//
//  KagentAgentActivity.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// What the Agents tab shows beside an agent for the sessions it has not finished.
///
/// An agent waiting for an answer is shown as waiting even while its other sessions keep running,
/// because waiting is what needs the user.
nonisolated struct KagentAgentActivity: Equatable, Sendable {
    // MARK: - Properties

    let waitingCount: Int
    let runningCount: Int

    // MARK: - Init

    init(sessions: [KagentActiveSession]) {
        waitingCount = sessions.filter(\.isWaitingForAnswer).count
        runningCount = sessions.filter(\.isRunning).count
    }

    // MARK: - Derived

    /// Nothing is running and nothing waits.
    var isIdle: Bool { waitingCount == 0 && runningCount == 0 }

    /// The mark shows waiting rather than running.
    var isWaiting: Bool { waitingCount > 0 }

    /// Sessions waiting or running, which is what the Mac sidebar counts.
    var count: Int { waitingCount + runningCount }

    /// How the state is read after the agent's name, such as "2 running" or "waiting for you".
    var label: String {
        if isWaiting {
            return String(localized: "waiting for you")
        }
        return runningCount == 1 ? String(localized: "running") : String(localized: "\(runningCount) running")
    }
}

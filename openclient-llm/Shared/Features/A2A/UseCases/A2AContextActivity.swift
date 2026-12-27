//
//  A2AContextActivity.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AContextActivity

/// Whether a context holds a task that has not finished.
///
/// One context may hold several tasks; whether it is running or waiting is a fact about its
/// tasks' states, read from `A2ATaskState`. It is the A2A form of the running and waiting marks
/// the chat list shows, so a context read from `ListTasks` means the same as one streaming on
/// this device.
nonisolated struct A2AContextActivity: Equatable, Sendable {
    nonisolated enum Kind: Equatable, Sendable {
        /// The agent has a task queued or working: the run is going on.
        case running
        /// A task stopped for the user to answer or sign in to something it uses.
        case waiting
    }

    /// The context the unfinished task belongs to.
    let contextID: String
    let kind: Kind

    /// The A2A ids of the context's unfinished tasks, which a stop cancels by id. Empty when
    /// nothing unfinished is known by id.
    var taskIDs: [String]

    var isRunning: Bool { kind == .running }
    var isWaitingForUser: Bool { kind == .waiting }

    /// The activity of one context from its tasks, or `nil` when none of them is running or
    /// waiting. A context parks one task on a question while another is queued: a waiting task
    /// means the agent wants the user, so that is what a row says. A running task with none
    /// waiting reads as running.
    static func derive(contextID: String, from tasks: [A2ATask]) -> A2AContextActivity? {
        // A task is unfinished while it is not terminal: running (submitted or working), or
        // waiting for the user (input-required, auth-required). A waiting task parks one task on
        // a question, which is what the row should say, so it outranks a queued one. A task the
        // protocol left unspecified claims nothing: it reads as neither running nor waiting.
        let unfinished = tasks.filter { !$0.status.state.isTerminal }
        guard !unfinished.isEmpty else { return nil }
        let waiting = unfinished.contains { $0.status.state.isWaitingForUser }
        let running = unfinished.contains { $0.status.state.isRunning }
        guard waiting || running else { return nil }
        let kind: Kind = waiting ? .waiting : .running
        return A2AContextActivity(
            contextID: contextID,
            kind: kind,
            taskIDs: unfinished.map(\.id)
        )
    }

    /// Groups every unfinished task by its context and derives each context's activity.
    static func derive(from tasks: [A2ATask]) -> [String: A2AContextActivity] {
        let byContext = Dictionary(grouping: tasks.filter { !$0.contextID.isEmpty }, by: \.contextID)
        var result: [String: A2AContextActivity] = [:]
        for (contextID, tasks) in byContext {
            if let activity = derive(contextID: contextID, from: tasks) {
                result[contextID] = activity
            }
        }
        return result
    }
}

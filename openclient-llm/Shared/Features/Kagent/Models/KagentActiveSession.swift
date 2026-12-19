//
//  KagentActiveSession.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// A session of an agent that holds a task which has not finished.
///
/// kagent's `Session` carries no field for this: whether a session is busy is a fact about its
/// tasks, so `state` is the same `KagentTurnState` a live turn reports. One run therefore means
/// the same thing in the Agents tab's answer as it does in the chat that streams it.
nonisolated struct KagentActiveSession: Equatable, Identifiable, Sendable {
    /// The session the unfinished task belongs to, which is the task's A2A `context_id`.
    let sessionID: String
    /// `submitted` or `working` while the run goes on, or a state that waits for the user.
    let state: KagentTurnState
    /// The A2A ids of the session's unfinished tasks, which are what a stop cancels. Empty when
    /// nothing unfinished is known by its id.
    var taskIDs: [String] = []

    var id: String { sessionID }

    /// The agent has this session going, or has it queued.
    var isRunning: Bool { state.isRunning }

    /// The run stopped for the user to answer or to sign in to something it uses.
    var isWaitingForAnswer: Bool { state.isWaitingForUser }
}

// MARK: - Chat-list mark

/// What a chat-list row draws for a session that holds a task which has not finished.
nonisolated enum KagentSessionActivityMark: Equatable, Sendable {
    /// The agent has the session going, or has it queued.
    case running
    /// The run stopped for the user to answer.
    case waiting

    var label: String {
        switch self {
        case .running: String(localized: "Running")
        case .waiting: String(localized: "Waiting for you")
        }
    }
}

extension KagentSessionSummary {
    /// The mark a chat-list row draws for this session, `nil` when it holds nothing unfinished.
    ///
    /// A task waiting for the user is marked waiting, and one going on is marked running. The
    /// lifecycle badge wins over both when the session is going away or has failed, as it outranks
    /// everything else in a row: the chat offers nothing there for the mark to lead to, so the
    /// badge saying why is what the row shows. Any other badge, a session being created, resumed,
    /// or suspended, gives way to the mark, since what the session is doing now is what the reader
    /// wants. A task in a state this build does not know shows nothing, as the row cannot say what
    /// it means.
    func activityMark(for activity: KagentActiveSession?) -> KagentSessionActivityMark? {
        let isGoingAway = state == .deleting || state == .deleted || operation == .delete
        guard let activity, activity.isWaitingForAnswer || activity.isRunning else { return nil }
        guard !isGoingAway, state != .failed else { return nil }
        return activity.isWaitingForAnswer ? .waiting : .running
    }
}

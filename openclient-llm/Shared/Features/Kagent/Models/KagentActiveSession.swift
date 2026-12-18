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

    var id: String { sessionID }

    /// The agent has this session going, or has it queued.
    var isRunning: Bool { state.isRunning }

    /// The run stopped for the user to answer or to sign in to something it uses.
    var isWaitingForAnswer: Bool { state.isWaitingForUser }
}

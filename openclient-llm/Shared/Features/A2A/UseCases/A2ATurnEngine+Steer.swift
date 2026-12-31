//
//  A2ATurnEngine+Steer.swift
//  openclient-llm
//
//  Created by Joe Stump on 28/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// How a message sent while the agent works redirects it, as one does in a chat with a model. A2A
/// has no way to add a message to a running task, so the chat stops the task, keeps what the reply
/// holds so far, and sends the message as the context's next turn.
extension A2ATurnEngine {
    // MARK: - Steering

    /// Whether the draft can be sent into the turn that is running.
    var canSteer: Bool {
        isTurnActive && !isSteering && acceptsDraft
    }

    /// Sends the draft in place of the turn that is running.
    func steer() {
        guard canSteer else { return }
        flushText()
        isSteering = true
        steerOnceNamed()
    }

    /// Replaces the turn with the draft that waits for it, once the server has named its task.
    /// Before that there is no run to stop, and a message still on its way, or held back by a stop
    /// or a refusal, would be lost with its turn. The draft stays in the composer until then, and
    /// a turn that ends first sends it.
    func steerOnceNamed() {
        guard isSteering, !isCancelRequested, let taskID, let endingTurn = turnTask,
              turnOutcome == nil, turnFailure == nil else { return }
        // The draft was cleared, or a question arrived, while it waited.
        guard acceptsDraft else {
            isSteering = false
            return
        }
        isCancelRequested = true
        activeTurn?.cancel()
        endingTurn.cancel()
        stopRun(taskID, after: endingTurn)
        turnDidEnd(isReplaced: true)
    }
}

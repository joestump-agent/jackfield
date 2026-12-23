//
//  A2ATurnEvent.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2ATurnEvent

/// What one event of a turn's stream means to the feature, mapped inside the repository so no
/// wire type leaves it. The shape follows `KagentTurnEvent`, which the agent chat's view models
/// consume, so that chat can move onto this client without rewriting that logic.
nonisolated enum A2ATurnEvent: Equatable, Sendable {
    /// A frame named the task the agent runs for this turn, and the context it runs in. Sent
    /// once per stream. A new chat has no context until a frame names one, so it carries it.
    case taskStarted(id: String, contextID: String)
    /// The task changed state.
    case stateChanged(A2ATaskState)
    /// When the server recorded the state the task is in.
    case statusTimestamp(Date)
    /// Text to append to the artifact with this id.
    case textAppended(id: String, text: String)
    /// The whole text of the artifact with this id, replacing what it held.
    case textReplaced(id: String, text: String)
    /// A file or data part of the artifact with this id. Its content is agent-authored: it is
    /// carried as data and never acted on.
    case part(id: String, part: A2APart)
    /// A message from the agent that is not an artifact: a direct reply, a note attached to the
    /// task's state, or a message of the task's history sent once as it is first seen.
    case message(A2AMessage)
    /// The turn ended in this state. A stream ends on a terminal state and on a waiting one.
    /// Later frames of the same stream only complete content.
    case finished(A2ATaskState)
    /// The stream failed. What arrived before is kept.
    case failed(A2AError)
}

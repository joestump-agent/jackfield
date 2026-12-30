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
/// wire type leaves it. The shape follows `AgentTurnEvent`, which the agent chat's view models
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
    /// The agent's thinking to append to the thought with this id.
    case thoughtAppended(id: String, text: String)
    /// The whole thinking of the thought with this id.
    case thoughtReplaced(id: String, text: String)
    /// A tool call the agent made.
    case toolCall(AgentToolActivity)
    /// The result of a tool call, matched to its call by the call id both carry.
    case toolResult(AgentToolActivity)
    /// A2UI messages the agent sent, which the chat folds into its surfaces through
    /// `A2UISurfaceStore`. One per A2UI data part of an artifact, beside its text and tools.
    case a2ui(A2UIBatch)
    /// A file or data part of an artifact, named by its place in the artifact through
    /// `AgentTranscriptID`, without a task. Its content is agent-authored: it is carried as data
    /// and never acted on.
    case part(id: String, part: A2APart)
    /// A message from the agent that is not an artifact: a direct reply, a note attached to the
    /// task's state, or a message of the task's history sent once as it is first seen.
    case message(A2AMessage)
    /// The agent asked the user something with its `ask_user` tool and the turn waits for the
    /// answer. `finished` follows, in the waiting state.
    case questionAsked(KagentQuestionRequest)
    /// The tokens the turn has used so far, as the latest frame that said so counted them. A task's
    /// count is the turn's total; one of its artifacts stands in for it until the total arrives.
    case usageReported(TokenUsage)
    /// The turn ended in this state. A stream ends on a terminal state and on a waiting one.
    /// Later frames of the same stream only complete content.
    case finished(A2ATaskState)
    /// The stream failed. What arrived before is kept.
    case failed(A2AError)
}

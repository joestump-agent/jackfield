//
//  AgentTurnEvent.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - AgentTurnState

/// What an A2A task's state means to a turn. It is not the protocol enum: the states a turn's
/// UI distinguishes are kept, and the rest fall into `.unknown`.
nonisolated enum AgentTurnState: Equatable, Sendable {
    case submitted
    case working
    case completed
    case failed
    case cancelled
    case rejected
    /// The agent stopped and waits for the user to answer or approve something. The stream ends
    /// here; the chat can answer the questions of `ask_user`, and nothing else yet.
    case inputRequired
    /// The agent stopped and waits for the user to sign in to something it uses.
    case authRequired
    /// The stream ended before the task reached a state that ends a turn. Partial output stays.
    case interrupted
    /// A state this build does not know, including the protocol's unspecified value.
    case unknown

    /// Whether the task stopped waiting on the user rather than running.
    var isWaitingForUser: Bool {
        self == .inputRequired || self == .authRequired
    }

    /// Whether the agent has the task, or holds it queued: the run is going on. This is what a
    /// running indicator reads, in a chat and across the app's session lists alike.
    var isRunning: Bool {
        self == .submitted || self == .working
    }

    /// Whether anything is going on that the user has not seen the end of: the run is going, or it
    /// waits on them. A state this build does not know is not treated as activity.
    var isActive: Bool {
        isRunning || isWaitingForUser
    }

    /// Whether nothing more will arrive for the turn.
    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled, .rejected, .inputRequired, .authRequired, .interrupted: true
        case .submitted, .working, .unknown: false
        }
    }
}

// MARK: - AgentToolActivity

/// One tool call an agent made, or its result. Tool names, arguments, and responses are
/// agent-authored content: they are shown as verbatim text and never acted on.
nonisolated struct AgentToolActivity: Equatable, Sendable {
    /// Stable identity of the artifact the call or result arrived in.
    let id: String
    /// The call id the agent gave, empty when it gave none. A result is matched to its call by it.
    let callID: String
    let name: String
    /// The arguments as JSON text. Empty when absent.
    var arguments: String
    /// The response as JSON text once it arrived.
    var response: String?
    /// The tokens of the model response that made the call, when kagent said.
    var usage: TokenUsage?

    /// The key a call and its result share.
    var pairingKey: String {
        callID.isEmpty ? name : callID
    }
}

// MARK: - AgentTranscript

/// A session's transcript as the server stored it, and the newest task status timestamp the
/// server holds for the session, when it said one. The timestamp is what a returning chat
/// compares the session against, so that it asks only for what changed since.
nonisolated struct AgentTranscript: Equatable, Sendable {
    /// The transcript's entries, oldest first.
    let entries: [AgentTranscriptEntry]
    let lastActivityAt: Date?

    /// Whether the session's last turn is not over: it waits for an answer, or still runs.
    var endsWithOpenTurn: Bool {
        switch entries.last {
        case .questionAsked, .turnRunning: true
        default: false
        }
    }

    /// Whether the session's transcript holds the user message sent under this A2A id. A stored
    /// message keeps the id it was sent with, so this is how a chat finds a turn whose stream closed
    /// before any frame named the task it runs as.
    func holds(messageID: String) -> Bool {
        entries.contains { entry in
            guard case .message(let id, let role, _, _, _) = entry else { return false }
            return role == .user && id == messageID
        }
    }
}

// MARK: - AgentTranscriptEntry

/// One item of a session's transcript, read back from the server. It is the same content the
/// events of a live turn produce, without the stream.
nonisolated enum AgentTranscriptEntry: Equatable, Sendable {
    /// `sentAt` is where the server placed the message on the session's timeline, when it said.
    /// `usage` is the token usage of the whole turn, carried by the turn's last agent text.
    case message(
        id: String, role: AgentTranscriptEntry.Role, text: String, sentAt: Date? = nil, usage: TokenUsage? = nil
    )
    /// What the agent thought before a reply or a tool call, which is not part of its answer.
    case thought(id: String, text: String)
    case tool(AgentToolActivity)
    /// A2UI messages a stored artifact holds, applied to the chat's surfaces when read.
    case a2ui(A2UIBatch)
    /// A turn of the session ended in this state. `completed` turns are not reported.
    case turnEnded(id: String, state: AgentTurnState)
    /// A turn of the session is parked on these questions.
    case questionAsked(KagentQuestionRequest)
    /// The turn's task is still running on the server, so its reply so far is not the whole of
    /// it. It follows the entries of that task.
    case turnRunning(taskID: String)

    nonisolated enum Role: Equatable, Sendable {
        case user
        case agent
    }
}

// MARK: - AgentTurnEvent

/// What one frame of a turn's A2A stream means to the feature, mapped from `StreamResponse`.
/// Text arrives under the id of the block it belongs to: appended to it, or replacing it.
nonisolated enum AgentTurnEvent: Equatable, Sendable {
    /// A frame named the task the agent runs for this turn, and the context it runs in. A new
    /// chat has no context until a frame names one, so it carries it.
    case taskStarted(id: String, contextID: String)
    /// The task changed state and the turn goes on.
    case stateChanged(AgentTurnState)
    /// Text to append to the block with this id.
    case textAppended(id: String, text: String)
    /// The whole text of the block with this id, replacing what it held.
    case textReplaced(id: String, text: String)
    /// The agent's thinking to append to the thought with this id.
    case thoughtAppended(id: String, text: String)
    /// The whole thinking of the thought with this id.
    case thoughtReplaced(id: String, text: String)
    case toolCall(AgentToolActivity)
    case toolResult(AgentToolActivity)
    /// A2UI messages the agent sent, which the chat folds into its surfaces through
    /// `A2UISurfaceStore`. One per A2UI data part of an artifact, beside its text and tools.
    case a2ui(A2UIBatch)
    /// The agent asked the user something and the turn waits for the answer. `finished` follows.
    case questionAsked(KagentQuestionRequest)
    /// The tokens the turn has used so far, as the latest frame that said so counted them.
    case usageReported(TokenUsage)
    /// A frame carried the task's status as of this server time. The chat keeps the newest one
    /// it has seen, so that a later check of the session asks only for what is newer.
    case statusTimestamp(Date)
    /// The turn ended in this state. Later frames of the same stream only complete content.
    case finished(AgentTurnState)
    /// The stream failed. What arrived before is kept.
    case failed(AgentChatError)
}

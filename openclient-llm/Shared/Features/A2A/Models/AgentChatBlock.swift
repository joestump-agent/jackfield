//
//  AgentChatBlock.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - AgentChatBlock

/// One row of an agent chat. A row's `id` is an `AgentTranscriptID`, built by the stream bridge
/// or by the stored reader, except a user message's, which is the A2A id it was sent under.
nonisolated enum AgentChatBlock: Equatable, Identifiable, Sendable {
    case userMessage(id: String, text: String, sentAt: Date)
    /// `sentAt` is the time the server gave a stored reply; a reply still arriving has none.
    /// `usage` is the token usage of the whole turn, on the last text the agent wrote in it.
    case agentText(id: String, text: String, isStreaming: Bool, sentAt: Date? = nil, usage: TokenUsage? = nil)
    /// What the agent thought before the text or the tool calls that follow it.
    case thought(id: String, text: String)
    case tool(AgentChatToolRow)
    /// The surfaces a batch of A2UI messages created, rendered from the chat's surface store.
    case a2ui(A2UIBatch)
    case notice(AgentChatNotice)

    var id: String {
        switch self {
        case .userMessage(let id, _, _): id
        case .agentText(let id, _, _, _, _): id
        case .thought(let id, _): id
        case .tool(let row): row.id
        case .a2ui(let batch): batch.id
        case .notice(let notice): notice.id
        }
    }

    var text: String? {
        switch self {
        case .userMessage(_, let text, _): text
        case .agentText(_, let text, _, _, _): text
        case .thought, .tool, .a2ui, .notice: nil
        }
    }

    /// Adds to the text of a reply or a thought. The row lets go of its text first, so the text grows in place instead
    /// of being copied each time.
    mutating func appendText(_ addition: String) {
        switch self {
        case .agentText(let id, var text, let isStreaming, let sentAt, let usage):
            self = .thought(id: id, text: "")
            text += addition
            self = .agentText(id: id, text: text, isStreaming: isStreaming, sentAt: sentAt, usage: usage)
        case .thought(let id, var text):
            self = .thought(id: id, text: "")
            text += addition
            self = .thought(id: id, text: text)
        case .userMessage, .tool, .a2ui, .notice:
            break
        }
    }
}

/// A tool call with its result once it arrived.
nonisolated struct AgentChatToolRow: Equatable, Sendable {
    let id: String
    var activity: AgentToolActivity
    /// The id the result arrived under, once it did. A task snapshot repeats what its stream
    /// already brought, and the result is recognized by it.
    var resultID: String?
    /// Whether the call's turn ended before a result arrived. Such a call is no longer running,
    /// and a later call is never taken for it.
    var endedWithoutResult = false

    /// What the row of such a call reads as its result. It starts with the prefix the regular
    /// chat gives a skipped call, which is what makes the row read as skipped.
    static let endedWithoutResultText = "Tool execution skipped: the turn ended before this tool returned."

    /// What the local mirror writes a tool call's `agentSourceID` as: the row's transcript id
    /// with this suffix. No transcript id ends in it, so the result's is the row's id itself.
    static let callSourceIDSuffix = "/call"

    /// The `agentSourceID` the mirror writes the call message of this row with.
    var callSourceID: String {
        id + Self.callSourceIDSuffix
    }

    /// The row id a tool call message's `agentSourceID` names, or `nil` when it was not written
    /// that way.
    static func rowID(ofCallSourceID sourceID: String) -> String? {
        guard sourceID.hasSuffix(callSourceIDSuffix) else { return nil }
        return String(sourceID.dropLast(callSourceIDSuffix.count))
    }

    /// The artifact the call arrived in, as its transcript id names it. One artifact is one model
    /// response, so the calls of one artifact are one round of the activity feed.
    var artifactID: String {
        AgentTranscriptID(id)?.artifactID ?? id
    }
}

/// How a turn ended other than by completing, or why something failed. The text is already
/// localized: it never carries a server payload.
nonisolated enum AgentChatNotice: Equatable, Identifiable, Sendable {
    case turnEnded(id: String, state: AgentTurnState)
    /// An earlier turn asked a question and the conversation went on without an answer to it.
    case questionUnanswered(id: String)
    case failure(id: String, message: String)
    /// A2UI messages the agent sent that could not be read, so the interface they describe is
    /// not shown.
    case surfaceUnreadable(id: String)

    var id: String {
        switch self {
        case .turnEnded(let id, _): id
        case .questionUnanswered(let id): id
        case .failure(let id, _): id
        case .surfaceUnreadable(let id): id
        }
    }
}

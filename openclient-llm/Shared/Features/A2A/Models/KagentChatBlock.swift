//
//  KagentChatBlock.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentChatBlock

/// One row of a kagent chat. Rows exist only in the ViewModel's memory: a kagent chat is never
/// written to the local `Conversation` store, sync, widgets, or backups.
nonisolated enum KagentChatBlock: Equatable, Identifiable, Sendable {
    case userMessage(id: String, text: String, sentAt: Date)
    /// `sentAt` is the time the server gave a stored reply; a reply still arriving has none.
    /// `usage` is the token usage of the whole turn, on the last text the agent wrote in it.
    case agentText(id: String, text: String, isStreaming: Bool, sentAt: Date? = nil, usage: TokenUsage? = nil)
    /// What the agent thought before the text or the tool calls that follow it.
    case thought(id: String, text: String)
    case tool(KagentChatToolRow)
    /// The surfaces a batch of A2UI messages created, rendered from the chat's surface store.
    case a2ui(KagentA2UIBatch)
    case notice(KagentChatNotice)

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
}

/// A tool call with its result once it arrived.
nonisolated struct KagentChatToolRow: Equatable, Sendable {
    let id: String
    var activity: KagentToolActivity
    /// The id the result arrived under, once it did. A task snapshot repeats what its stream
    /// already brought, and the result is recognized by it.
    var resultID: String?
    /// Whether the call's turn ended before a result arrived. Such a call is no longer running,
    /// and a later call is never taken for it.
    var endedWithoutResult = false

    /// What the row of such a call reads as its result. It starts with the prefix the regular
    /// chat gives a skipped call, which is what makes the row read as skipped.
    static let endedWithoutResultText = "Tool execution skipped: the turn ended before this tool returned."

    /// The artifact the call arrived in. One artifact is one model response, so the calls of one
    /// artifact are one round of the activity feed.
    var artifactID: String {
        guard let slash = id.lastIndex(of: "/") else { return id }
        return String(id[..<slash])
    }
}

/// How a turn ended other than by completing, or why something failed. The text is already
/// localized: it never carries a server payload.
nonisolated enum KagentChatNotice: Equatable, Identifiable, Sendable {
    case turnEnded(id: String, state: KagentTurnState)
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

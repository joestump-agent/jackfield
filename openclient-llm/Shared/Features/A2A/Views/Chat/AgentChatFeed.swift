//
//  AgentChatFeed.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - AgentChatRound

/// One round of an agent's run: one model response that called tools, with what the agent
/// thought before calling them. It is the agent chat's counterpart of the regular chat's round.
nonisolated struct AgentChatRound: Equatable, Sendable {
    let id: String
    /// 1-based position of the round within the current user turn.
    let index: Int
    /// The artifact the round's calls arrived in.
    let artifactID: String
    var reasoning: String?
    /// The tokens of the model response that made the calls, when kagent said.
    var usage: TokenUsage?
    var tools: [AgentChatToolRow]
}

// MARK: - AgentChatFeedItem

/// One thing an agent transcript shows. The chat's rows are regrouped the way the regular chat
/// shows a run: a reply carries the thinking before it, and tool calls are cards of one round each.
nonisolated enum AgentChatFeedItem: Equatable, Identifiable, Sendable {
    /// A message or a notice. `reasoning` is what the agent thought before a reply.
    case block(AgentChatBlock, reasoning: String?)
    case round(AgentChatRound)
    /// Thinking that neither a reply nor a tool call has followed yet.
    case thinking(id: String, text: String)
    /// A reply in which the agent's harness compacted its context, shown folded.
    case checkpoint(AgentChatCheckpoint, reasoning: String?)

    var id: String {
        switch self {
        case .block(let block, _): block.id
        case .round(let round): round.id
        case .thinking(let id, _): id
        case .checkpoint(let checkpoint, _): checkpoint.id
        }
    }

    /// Whether the item begins with a row of the activity feed: a thinking chip or a tool call.
    var startsWithActivity: Bool {
        switch self {
        case .block(.agentText, let reasoning): !(reasoning ?? "").isEmpty
        case .block, .checkpoint: false
        case .round, .thinking: true
        }
    }
}

// MARK: - AgentChatFeed

nonisolated enum AgentChatFeed {
    /// What stands between two thoughts that are one stretch.
    static let thoughtSeparator = "\n\n"

    /// The transcript's rows as the feed shows them, in order.
    /// - parameter checkpoint: Finds the checkpoint a finished reply is. Searching a reply reads all of its text, so a
    ///   caller that maps the same rows again keeps what it found.
    static func items(
        for blocks: [AgentChatBlock],
        checkpoint: (AgentChatBlock) -> AgentChatCheckpoint? = AgentChatCheckpoint.init(block:)
    ) -> [AgentChatFeedItem] {
        var items: [AgentChatFeedItem] = []
        var thought: (id: String, text: String)?
        var roundCount = 0
        for block in blocks {
            switch block {
            case .thought(let id, let text):
                // Thinking with nothing between it is one stretch of thought.
                thought = thought.map { ($0.id, $0.text + thoughtSeparator + text) } ?? (id, text)
            case .tool(let row):
                if thought == nil, case .round(var round)? = items.last, round.artifactID == row.artifactID {
                    round.tools.append(row)
                    items[items.count - 1] = .round(round)
                } else {
                    roundCount += 1
                    items.append(.round(AgentChatRound(
                        id: "round/\(row.id)", index: roundCount, artifactID: row.artifactID,
                        reasoning: thought?.text, usage: row.activity.usage, tools: [row]
                    )))
                    thought = nil
                }
            case .agentText(_, _, let isStreaming, _, _):
                // A reply still arriving may not be whole, so it is only searched once it is done.
                if !isStreaming, let checkpoint = checkpoint(block) {
                    items.append(.checkpoint(checkpoint, reasoning: thought?.text))
                } else {
                    items.append(.block(block, reasoning: thought?.text))
                }
                thought = nil
            case .userMessage, .a2ui, .notice:
                if let thought { items.append(.thinking(id: thought.id, text: thought.text)) }
                thought = nil
                // Rounds are counted within the turn a user message starts.
                if case .userMessage = block { roundCount = 0 }
                items.append(.block(block, reasoning: nil))
            }
        }
        if let thought { items.append(.thinking(id: thought.id, text: thought.text)) }
        return items
    }
}

extension AgentChatCheckpoint {
    /// The checkpoint a row is, or `nil` for any other row.
    nonisolated init?(block: AgentChatBlock) {
        guard case .agentText(let id, let text, _, let sentAt, let usage) = block else { return nil }
        self.init(id: id, text: text, sentAt: sentAt, usage: usage)
    }
}

// MARK: - Transcript

/// A message of an agent transcript, with what the agent thought before it.
nonisolated enum AgentChatMessage: Equatable, Sendable {
    /// A user message or a reply.
    case block(AgentChatBlock, reasoning: String?)
    /// A reply in which the agent's harness compacted its context, shown folded.
    case checkpoint(AgentChatCheckpoint, reasoning: String?)
}

extension AgentChatFeed {
    /// The kagent adapter onto the shared chat transcript: the feed's items as `ChatTranscriptItem`s, which the chat
    /// lays out, spaces, and scrolls as it does any chat's.
    /// - parameter isTurnActive: Whether a turn is running, which keeps thinking at the end of the feed active.
    /// - parameter showsDebugDetails: The Show Agent Debug Details setting, for the round cards.
    @MainActor
    static func transcriptItems(
        for blocks: [AgentChatBlock],
        isTurnActive: Bool,
        showsDebugDetails: Bool,
        callStates: AgentToolCallStateCache = AgentToolCallStateCache(),
        checkpoint: (AgentChatBlock) -> AgentChatCheckpoint? = AgentChatCheckpoint.init(block:)
    ) -> [ChatTranscriptItem<AgentChatMessage>] {
        let feed = items(for: blocks, checkpoint: checkpoint)
        return feed.enumerated().map { index, item in
            switch item {
            case .block(.notice(let notice), _):
                return .notice(id: notice.id, text: notice.text, symbolName: notice.symbolName)
            case .block(let block, let reasoning):
                return .message(
                    id: block.id,
                    .block(block, reasoning: reasoning),
                    opensWithActivity: item.startsWithActivity
                )
            case .checkpoint(let checkpoint, let reasoning):
                return .message(
                    id: checkpoint.id,
                    .checkpoint(checkpoint, reasoning: reasoning),
                    opensWithActivity: item.startsWithActivity
                )
            case .round(let round):
                return .round(id: round.id, AgentRoundCardState(
                    roundIndex: round.index,
                    reasoning: round.reasoning,
                    usage: round.usage,
                    toolCalls: round.tools.map { callStates.state(for: $0.callSource) },
                    showsDebugDetails: showsDebugDetails
                ))
            case .thinking(let id, let text):
                return .thinking(id: id, text: text, isActive: isTurnActive && index == feed.count - 1)
            }
        }
    }

    /// The date of the first dated message among the items in view, for the date shown while the reader scrolls.
    @MainActor
    static func visibleDate(in items: [ChatTranscriptItem<AgentChatMessage>], visibleIDs: [String]) -> Date? {
        let visible = Set(visibleIDs)
        for case .message(let id, let message, _) in items where visible.contains(id) {
            switch message {
            case .block(.userMessage(_, _, let sentAt), _): return sentAt
            case .block(.agentText(_, _, _, let sentAt?, _), _): return sentAt
            case .checkpoint(let checkpoint, _):
                if let sentAt = checkpoint.sentAt { return sentAt }
            case .block: continue
            }
        }
        return nil
    }
}

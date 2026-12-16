//
//  KagentChatFeed.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentChatRound

/// One round of an agent's run: one model response that called tools, with what the agent
/// thought before calling them. It is the kagent chat's counterpart of the regular chat's round.
nonisolated struct KagentChatRound: Equatable, Sendable {
    let id: String
    /// 1-based position of the round within the current user turn.
    let index: Int
    /// The artifact the round's calls arrived in.
    let artifactID: String
    var reasoning: String?
    /// The tokens of the model response that made the calls, when kagent said.
    var usage: TokenUsage?
    var tools: [KagentChatToolRow]
}

// MARK: - KagentChatFeedItem

/// One thing a kagent transcript shows. The chat's rows are regrouped the way the regular chat
/// shows a run: a reply carries the thinking before it, and tool calls are cards of one round each.
nonisolated enum KagentChatFeedItem: Equatable, Identifiable, Sendable {
    /// A message or a notice. `reasoning` is what the agent thought before a reply.
    case block(KagentChatBlock, reasoning: String?)
    case round(KagentChatRound)
    /// Thinking that neither a reply nor a tool call has followed yet.
    case thinking(id: String, text: String)
    /// A reply in which the agent's harness compacted its context, shown folded.
    case checkpoint(KagentChatCheckpoint, reasoning: String?)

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

    /// Whether the item ends with a row of the activity feed.
    var endsWithActivity: Bool {
        switch self {
        case .block, .checkpoint: false
        case .round, .thinking: true
        }
    }
}

// MARK: - KagentChatFeed

nonisolated enum KagentChatFeed {
    /// The gap between two messages, as in the regular chat.
    static let messageSpacing: Double = 16
    /// The gap between two rows of the activity feed, within a card and across adjacent cards.
    static let activitySpacing: Double = 8

    /// The transcript's rows as the feed shows them, in order.
    static func items(for blocks: [KagentChatBlock]) -> [KagentChatFeedItem] {
        var items: [KagentChatFeedItem] = []
        var thought: (id: String, text: String)?
        var roundCount = 0
        for block in blocks {
            switch block {
            case .thought(let id, let text):
                // Thinking with nothing between it is one stretch of thought.
                thought = thought.map { ($0.id, $0.text + "\n\n" + text) } ?? (id, text)
            case .tool(let row):
                if thought == nil, case .round(var round)? = items.last, round.artifactID == row.artifactID {
                    round.tools.append(row)
                    items[items.count - 1] = .round(round)
                } else {
                    roundCount += 1
                    items.append(.round(KagentChatRound(
                        id: "round/\(row.id)", index: roundCount, artifactID: row.artifactID,
                        reasoning: thought?.text, usage: row.activity.usage, tools: [row]
                    )))
                    thought = nil
                }
            case .agentText(let id, let text, _, let sentAt, let usage):
                if let checkpoint = KagentChatCheckpoint(id: id, text: text, sentAt: sentAt, usage: usage) {
                    items.append(.checkpoint(checkpoint, reasoning: thought?.text))
                } else {
                    items.append(.block(block, reasoning: thought?.text))
                }
                thought = nil
            case .userMessage, .notice:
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

    /// The gap above an item: activity rows sit close together, everything else a message apart.
    static func spacing(after previous: KagentChatFeedItem, before next: KagentChatFeedItem) -> Double {
        previous.endsWithActivity && next.startsWithActivity ? activitySpacing : messageSpacing
    }
}

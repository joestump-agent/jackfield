//
//  ChatTranscriptItem.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// One row of a chat transcript, whichever chat provider wrote it. A provider adapts its own transcript into these
/// items, and `ChatTranscriptList` lays them out and draws every row except the messages, which the provider draws
/// with `MessageBubbleView` and the actions it supports. `Message` is the provider's own message type.
enum ChatTranscriptItem<Message: Equatable>: Equatable, Identifiable {
    /// A message. `opensWithActivity` tells whether its row starts with an activity row, its thinking.
    case message(id: String, Message, opensWithActivity: Bool)
    /// One round of tool calls.
    case round(id: String, AgentRoundCardState)
    /// Thinking that neither a reply nor a tool call has followed yet. `isActive` while the model is still at it.
    case thinking(id: String, text: String, isActive: Bool)
    /// A line about the conversation rather than a message in it, such as how a turn ended. `text` is localized.
    case notice(id: String, text: String, symbolName: String)

    var id: String {
        switch self {
        case .message(let id, _, _), .round(let id, _), .thinking(let id, _, _), .notice(let id, _, _): id
        }
    }

    /// Whether the item begins with a row of the activity feed: a thinking chip or a tool call.
    var startsWithActivity: Bool {
        switch self {
        case .message(_, _, let opensWithActivity): opensWithActivity
        case .round, .thinking: true
        case .notice: false
        }
    }

    /// Whether the item ends with a row of the activity feed.
    var endsWithActivity: Bool {
        switch self {
        case .round, .thinking: true
        case .message, .notice: false
        }
    }

    /// The gap above each item, in order, by `ChatTranscriptLayout`'s spacing rule.
    static func spacing(for items: [Self]) -> [CGFloat] {
        var previousEndsWithActivity: Bool?
        return items.map { item in
            defer { previousEndsWithActivity = item.endsWithActivity }
            return ChatTranscriptLayout.spacing(
                previousEndsWithActivity: previousEndsWithActivity,
                startsWithActivity: item.startsWithActivity
            )
        }
    }
}

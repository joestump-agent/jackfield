//
//  AgentChatBlockView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import SwiftUI

/// A message of an agent transcript, drawn through the chat's own message view so an agent chat looks and reads like
/// any other chat. The feed turns the other rows into the shared transcript's round cards, thinking, and notices. A
/// remote image a message names is never fetched: the address is the agent's choice, and fetching it would hand
/// whatever the agent put in it to that server.
///
/// A row is drawn again only when what it shows changes, so everything it draws is part of the comparison, or comes
/// from the live reply.
struct AgentChatBlockView: View, Equatable {
    // MARK: - Properties

    let block: AgentChatBlock
    /// The `ChatMessage` identity of the block, which the chat's engine keeps stable for its
    /// transcript id: the message view keeps state per message identity, so the same block must
    /// bring the same UUID on every render.
    let messageID: UUID
    /// What the agent thought before a reply, shown above it as the regular chat shows it.
    var reasoning: String?
    var showsTokenUsage = true
    /// The reply being written, for the row that is it. The row reads its text here, so streamed text draws this row
    /// again and no other.
    var liveReply: ChatLiveReply?

    /// When a reply the server has not dated yet first appeared.
    @State private var shownAt = Date()

    static func == (lhs: AgentChatBlockView, rhs: AgentChatBlockView) -> Bool {
        lhs.block == rhs.block && lhs.messageID == rhs.messageID && lhs.reasoning == rhs.reasoning
            && lhs.showsTokenUsage == rhs.showsTokenUsage && lhs.liveReply === rhs.liveReply
    }

    // MARK: - View

    var body: some View {
        switch block {
        case .userMessage(_, let text, let sentAt):
            MessageBubbleView(
                message: ChatMessage(
                    id: messageID,
                    role: .user,
                    content: text,
                    timestamp: sentAt
                ),
                blocksRemoteImages: true,
                showTokenUsage: false
            )
        case .agentText(let id, let text, let isStreaming, let sentAt, let usage):
            let live = liveReply.flatMap { $0.itemID == id ? $0.text : nil }
            MessageBubbleView(
                message: ChatMessage(
                    id: messageID,
                    role: .assistant,
                    content: live?.content ?? text,
                    reasoningContent: live == nil ? reasoning : live?.reasoning,
                    timestamp: sentAt ?? shownAt,
                    tokenUsage: usage
                ),
                blocksRemoteImages: true,
                isStreaming: isStreaming,
                showTokenUsage: showsTokenUsage
            )
        case .thought, .tool, .a2ui, .notice:
            // `AgentChatFeed.transcriptItems` makes these thinking, round cards, and notices;
            // `AgentChatSession` draws an A2UI row's surfaces itself.
            EmptyView()
        }
    }
}

// MARK: - Tool groups

/// Consecutive tool rows of an agent transcript, folded into one group row.
struct AgentChatToolGroupView: View {
    let rows: [AgentChatToolRow]

    var body: some View {
        AgentToolGroupView(calls: rows.map(\.callState), roundIndex: 1, showsDebugDetails: false)
            .padding(.leading, ChatTranscriptLayout.activityInset)
    }
}

// MARK: - Tool calls

extension AgentChatToolRow {
    /// The row as the regular chat's tool call row shows it. A tool name is the agent's own
    /// identifier, shown verbatim; kagent's `ask_user` is the one tool the chat itself answers,
    /// so it reads as the regular chat's Ask User.
    var callState: AgentToolCallState { AgentToolCallState(callSource) }

    var callSource: AgentToolCallState.Source {
        let isAskUser = activity.name == KagentTurnEventMapper.askUserToolName
        return AgentToolCallState.Source(
            id: id,
            name: activity.name,
            displayName: isAskUser ? BuiltInTool.askUser.displayName : MCPDisplayText.sanitize(
                activity.name,
                fallback: String(localized: "External tool"),
                maximumLength: 160
            ),
            arguments: activity.arguments,
            result: activity.response ?? (endedWithoutResult ? Self.endedWithoutResultText : nil),
            showsMonospacedName: !isAskUser
        )
    }
}

// MARK: - Notice text

extension AgentChatNotice {
    var text: String {
        switch self {
        case .turnEnded(_, let state):
            switch state {
            case .failed: String(localized: "The agent's turn failed.")
            case .cancelled: String(localized: "Stopped.")
            case .rejected: String(localized: "The agent declined to answer.")
            case .inputRequired:
                String(localized: """
                    The agent is waiting for an approval, which Jackfield does not support yet. \
                    Start a new chat to keep going.
                    """)
            case .authRequired:
                String(localized: """
                    The agent needs you to sign in to one of its tools, which Jackfield does not support yet.
                    """)
            case .interrupted: String(localized: "The reply was interrupted. What arrived is kept.")
            case .completed, .submitted, .working, .unknown: String(localized: "The turn ended.")
            }
        case .questionUnanswered:
            String(localized: "The agent asked a question here that was not answered.")
        case .failure(_, let message):
            message
        case .surfaceUnreadable:
            String(localized: "The agent sent an interface that could not be shown.")
        }
    }

    var symbolName: String {
        switch self {
        case .turnEnded(_, .cancelled): "stop.circle"
        case .turnEnded(_, .interrupted): "exclamationmark.circle"
        case .turnEnded: "hand.raised"
        case .questionUnanswered: "questionmark.bubble"
        case .failure, .surfaceUnreadable: "exclamationmark.triangle"
        }
    }
}

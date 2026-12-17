//
//  KagentChatBlockView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import CryptoKit
import Foundation
import SwiftUI

/// One row of a kagent transcript. Text goes through the chat's own message view, tool calls
/// through its tool call row, so a kagent chat looks and reads like any other chat. A remote image
/// a row names is never fetched: the address is the agent's choice, and fetching it would hand
/// whatever the agent put in it to that server.
struct KagentChatBlockView: View {
    // MARK: - Properties

    let block: KagentChatBlock
    /// What the agent thought before a reply, shown above it as the regular chat shows it.
    var reasoning: String?
    var showsTokenUsage = true

    /// When a reply the server has not dated yet first appeared.
    @State private var shownAt = Date()

    // MARK: - View

    var body: some View {
        switch block {
        case .userMessage(_, let text, let sentAt):
            MessageBubbleView(
                message: ChatMessage(
                    id: KagentChatBlockView.uuid(for: block.id),
                    role: .user,
                    content: text,
                    timestamp: sentAt
                ),
                blocksRemoteImages: true,
                showTokenUsage: false
            )
        case .agentText(_, let text, let isStreaming, let sentAt, let usage):
            MessageBubbleView(
                message: ChatMessage(
                    id: KagentChatBlockView.uuid(for: block.id),
                    role: .assistant,
                    content: text,
                    reasoningContent: reasoning,
                    timestamp: sentAt ?? shownAt,
                    tokenUsage: usage
                ),
                blocksRemoteImages: true,
                isStreaming: isStreaming,
                showTokenUsage: showsTokenUsage
            )
        case .thought(_, let text):
            KagentThinkingView(reasoning: text, isActive: false)
        case .tool(let row):
            // A tool row on its own is a round of one call.
            AgentRoundCardView(state: AgentRoundCardState(
                roundIndex: 1, reasoning: nil, usage: row.activity.usage,
                toolCalls: [row.callState], showsDebugDetails: false
            ))
        case .notice(let notice):
            noticeRow(notice)
        }
    }

    /// Aligned with the assistant text, which starts after its avatar.
    static let contentInset: CGFloat = 38

    // MARK: - Private

    private func noticeRow(_ notice: KagentChatNotice) -> some View {
        Label(notice.text, systemImage: notice.symbolName)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.leading, Self.contentInset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - KagentChatFeedItemView

/// One item of a kagent transcript's feed: a message, a notice, a round of tool calls, thinking
/// still waiting for what follows it, or a context checkpoint. Rounds and thinking use the
/// regular chat's activity views.
struct KagentChatFeedItemView: View {
    // MARK: - Properties

    let item: KagentChatFeedItem
    var showsTokenUsage = true
    var showsDebugDetails = false
    /// Whether the agent is still thinking: the item is the last one of a turn in progress.
    var isThinking = false

    // MARK: - View

    var body: some View {
        switch item {
        case .block(let block, let reasoning):
            KagentChatBlockView(block: block, reasoning: reasoning, showsTokenUsage: showsTokenUsage)
        case .round(let round):
            AgentRoundCardView(state: AgentRoundCardState(
                roundIndex: round.index,
                reasoning: round.reasoning,
                usage: round.usage,
                toolCalls: round.tools.map(\.callState),
                showsDebugDetails: showsDebugDetails
            ))
        case .thinking(_, let text):
            KagentThinkingView(reasoning: text, isActive: isThinking)
        case .checkpoint(let checkpoint, let reasoning):
            KagentChatCheckpointView(checkpoint: checkpoint, reasoning: reasoning, showsTokenUsage: showsTokenUsage)
        }
    }
}

// MARK: - KagentThinkingView

/// The regular chat's Thinking chip for thinking that stands on its own in a kagent transcript.
private struct KagentThinkingView: View {
    // MARK: - Properties

    let reasoning: String
    let isActive: Bool
    @State private var isExpanded = false

    // MARK: - View

    var body: some View {
        AgentThinkingRowView(reasoning: reasoning, isActive: isActive, isExpanded: $isExpanded)
            // Aligned with the assistant text and the round cards, which start after the avatar.
            .padding(.leading, 38)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Tool groups

/// Consecutive tool rows of a kagent transcript, folded into one group row.
struct KagentChatToolGroupView: View {
    let rows: [KagentChatToolRow]

    var body: some View {
        AgentToolGroupView(calls: rows.map(\.callState), roundIndex: 1, showsDebugDetails: false)
            .padding(.leading, KagentChatBlockView.contentInset)
    }
}

// MARK: - Tool calls

extension KagentChatToolRow {
    /// The row as the regular chat's tool call row shows it. A tool name is the agent's own
    /// identifier, shown verbatim; kagent's `ask_user` is the one tool the chat itself answers,
    /// so it reads as the regular chat's Ask User.
    var callState: AgentToolCallState {
        let isAskUser = activity.name == KagentTurnEventMapper.askUserToolName
        return AgentToolCallState(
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

// MARK: - Identity

extension KagentChatBlockView {
    /// A stable `UUID` for a block id. The chat message view keeps state per message identity,
    /// so the same block must map to the same UUID on every render.
    static func uuid(for id: String) -> UUID {
        if let parsed = UUID(uuidString: id) { return parsed }
        var bytes = Array(SHA256.hash(data: Data(id.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes.withUnsafeBytes { $0.loadUnaligned(as: UUID.self) }
    }
}

// MARK: - Notice text

extension KagentChatNotice {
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
        }
    }

    var symbolName: String {
        switch self {
        case .turnEnded(_, .cancelled): "stop.circle"
        case .turnEnded(_, .interrupted): "exclamationmark.circle"
        case .turnEnded: "hand.raised"
        case .questionUnanswered: "questionmark.bubble"
        case .failure: "exclamationmark.triangle"
        }
    }
}

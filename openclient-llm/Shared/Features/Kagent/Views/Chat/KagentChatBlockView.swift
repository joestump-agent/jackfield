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

/// A message of a kagent transcript, drawn through the chat's own message view so a kagent chat looks and reads like
/// any other chat. The feed turns the other rows into the shared transcript's round cards, thinking, and notices. A
/// remote image a message names is never fetched: the address is the agent's choice, and fetching it would hand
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
        case .thought, .tool, .a2ui, .notice:
            // `KagentChatFeed.transcriptItems` makes these thinking, round cards, and notices;
            // `KagentChatSession` draws an A2UI row's surfaces itself.
            EmptyView()
        }
    }
}

// MARK: - Tool groups

/// Consecutive tool rows of a kagent transcript, folded into one group row.
struct KagentChatToolGroupView: View {
    let rows: [KagentChatToolRow]

    var body: some View {
        AgentToolGroupView(calls: rows.map(\.callState), roundIndex: 1, showsDebugDetails: false)
            .padding(.leading, ChatTranscriptLayout.avatarInset)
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

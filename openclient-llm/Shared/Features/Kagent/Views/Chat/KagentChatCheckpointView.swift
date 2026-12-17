//
//  KagentChatCheckpointView.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// A reply in which the agent's harness compacted its context, folded into one row of the activity
/// feed's presentation. Expanding it shows the summary as the agent's message, without the markup
/// the harness wrote for the model.
struct KagentChatCheckpointView: View {
    // MARK: - Properties

    let checkpoint: KagentChatCheckpoint
    /// What the agent thought before the checkpoint.
    var reasoning: String?
    var showsTokenUsage = true

    @State private var isExpanded = false
    /// When a checkpoint the server has not dated yet first appeared.
    @State private var shownAt = Date()

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: KagentChatFeed.activitySpacing) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                AgentActivityRowHeader(
                    symbolName: "rectangle.compress.vertical",
                    title: title,
                    isActive: false,
                    isExpanded: isExpanded
                )
            }
            .buttonStyle(.plain)
            .disabled(checkpoint.summary.isEmpty)
            .agentActivitySurface()
            .padding(.leading, KagentChatBlockView.contentInset)
            .accessibilityLabel(title)
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityHint(String(localized: "Shows the summary the agent continues from."))

            if isExpanded {
                MessageBubbleView(
                    message: ChatMessage(
                        id: KagentChatBlockView.uuid(for: checkpoint.id),
                        role: .assistant,
                        content: checkpoint.summary,
                        reasoningContent: reasoning,
                        timestamp: checkpoint.sentAt ?? shownAt,
                        tokenUsage: checkpoint.usage
                    ),
                    blocksRemoteImages: true,
                    showTokenUsage: showsTokenUsage
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Private

    private var title: String {
        if let count = checkpoint.replacedMessageCount {
            String(localized: "\(count) earlier messages summarized")
        } else {
            String(localized: "Earlier messages summarized")
        }
    }
}

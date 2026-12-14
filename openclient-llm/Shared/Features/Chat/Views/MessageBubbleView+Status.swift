//
//  MessageBubbleView+Status.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/10/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension MessageBubbleView {
    /// The waiting state stays next to the avatar until the answer starts, also while the thinking above it streams.
    var showsThinkingIndicator: Bool {
        isStreaming && message.content.isEmpty
    }

    /// A finished response that only has thinking shows just that, without an empty row below it.
    var showsAssistantRow: Bool {
        isStreaming || message.isInterruptedResponse || !message.content.isEmpty || !message.attachments.isEmpty
            || !(message.webSearchResults ?? []).isEmpty
    }

    var thinkingIndicator: some View {
        Text(String(localized: "Thinking..."))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    var interruptionNotice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(String(localized: "Response interrupted"), systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
            if isLastMessage, let onRegenerateTapped {
                Button(action: onRegenerateTapped) {
                    Label(String(localized: "Retry Response"), systemImage: "arrow.clockwise")
                        .font(.caption)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.appAccent)
                .disabled(!isInterruptedRetryEnabled)
                .accessibilityHint(String(localized: "Starts a new response for this message."))
            }
        }
    }
}

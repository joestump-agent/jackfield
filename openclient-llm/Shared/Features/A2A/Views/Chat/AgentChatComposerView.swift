//
//  AgentChatComposerView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The composer of an agent chat: the chat's own text entry, Send, and Stop while a turn runs and there is nothing to
/// steer it with. It has none of the regular composer's model, attachment, and speech controls, which an agent has no
/// use for.
struct AgentChatComposerView: View {
    // MARK: - Properties

    @Binding var text: String
    /// Whether a turn is running, which replaces Send with Stop.
    let isStreaming: Bool
    /// Whether the text can be sent into the running turn, which brings Send back.
    let canSteer: Bool
    @FocusState.Binding var isFocused: Bool
    let onSend: () -> Void
    let onStop: () -> Void

    // MARK: - View

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ChatComposerField(text: $text, isFocused: $isFocused, onSubmit: onSend)

            if isStreaming, !canSteer {
                ChatComposerStopButton(action: onStop)
            } else {
                ChatComposerSendButton(isEnabled: hasText, action: onSend)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .chatComposerSurface()
        .frame(maxWidth: ChatTranscriptLayout.maxContentWidth)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Private

    private var hasText: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

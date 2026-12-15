//
//  KagentChatComposerView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The composer of a kagent chat: text entry, Send, and Stop while a turn runs. It has the
/// look and keys of the chat composer, with none of its model, attachment, and speech controls.
struct KagentChatComposerView: View {
    // MARK: - Properties

    @Binding var text: String
    /// Whether a turn is running, which replaces Send with Stop.
    let isStreaming: Bool
    @FocusState.Binding var isFocused: Bool
    let onSend: () -> Void
    let onStop: () -> Void

    // MARK: - View

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(String(localized: "Message..."), text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .textSelection(.enabled)
                .lineLimit(1...8)
                .focused($isFocused)
#if os(iOS)
                .submitLabel(.send)
#elseif os(macOS)
                .onKeyPress(keys: [.return]) { press in
                    guard press.modifiers == .shift else { return .ignored }
                    let newline = #selector(NSStandardKeyBindingResponding.insertNewlineIgnoringFieldEditor(_:))
                    NSApp.sendAction(newline, to: nil, from: nil)
                    return .handled
                }
#endif
                .onSubmit(onSend)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel(String(localized: "Message"))

            if isStreaming {
                stopButton
            } else {
                sendButton
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 25))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: 800)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Private

    private var hasText: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var stopButton: some View {
        Button(action: onStop) {
            Image(systemName: "stop.circle.fill")
                .font(.title2)
                .foregroundStyle(.red)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Stop"))
        .transition(.scale.combined(with: .opacity))
    }

    private var sendButton: some View {
        Button(action: onSend) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.title2)
                .foregroundStyle(hasText ? Color.appAccent : .secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!hasText)
        .accessibilityLabel(String(localized: "Send"))
        .transition(.scale.combined(with: .opacity))
    }
}

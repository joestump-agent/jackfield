//
//  ChatComposerField.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The text entry every chat composer shares, whichever chat provider it sends to. It grows up to five lines; Return
/// sends, and on macOS Shift-Return inserts a newline. A composer adds its own controls around it.
struct ChatComposerField: View {
    // MARK: - Properties

    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    let onSubmit: () -> Void

    // MARK: - View

    var body: some View {
        TextField(String(localized: "Message..."), text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .textSelection(.enabled)
            .lineLimit(1...5)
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
            .onSubmit(onSubmit)
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityLabel(String(localized: "Message"))
    }
}

// MARK: - Buttons

/// The composer's Send button. A composer that keeps it on screen without text passes `isEnabled`.
struct ChatComposerSendButton: View {
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.title2)
                .foregroundStyle(isEnabled ? Color.appAccent : .secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(String(localized: "Send"))
        .transition(.scale.combined(with: .opacity))
    }
}

/// The composer's Stop button, which ends the response under way.
struct ChatComposerStopButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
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
}

// MARK: - Surface

extension View {
    /// The glass surface every chat composer sits on, inset from the column's edges and from the bottom.
    func chatComposerSurface() -> some View {
        glassEffect(.regular, in: .rect(cornerRadius: 25))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
    }
}

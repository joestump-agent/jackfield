//
//  AgentToolInspectView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Debug sheet listing every stored field of one tool call, with a copy action.
struct AgentToolInspectView: View {
    // MARK: - Properties

    let call: AgentToolCallState
    let roundIndex: Int
    let roundUsage: TokenUsage?
    @Environment(\.dismiss) private var dismiss

    // MARK: - View

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Button {
                        copyToPasteboard(inspectText)
                    } label: {
                        Label(String(localized: "Copy Details"), systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    AgentToolInspectField(
                        title: String(localized: "Tool"),
                        value: call.displayToolName,
                        monospaced: true
                    )
                    AgentToolInspectField(title: String(localized: "Status"), value: statusText)
                    AgentToolInspectField(
                        title: String(localized: "Tool Call ID"),
                        value: call.displayToolCallId,
                        monospaced: true
                    )
                    AgentToolInspectField(title: String(localized: "Round"), value: String(roundIndex))
                    AgentToolInspectField(title: String(localized: "Round Token Usage"), value: usageText)
                    AgentToolInspectField(
                        title: String(localized: "Raw Arguments"),
                        value: MCPDisplayText.escapedForCodeDisplay(call.arguments),
                        monospaced: true
                    )
                    AgentToolInspectField(
                        title: String(localized: "Result"),
                        value: call.formattedResult ?? String(localized: "Waiting for the result..."),
                        monospaced: true
                    )
                }
                .padding(16)
            }
            .navigationTitle(String(localized: "Tool Call Details"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                }
            }
        }
#if os(macOS)
        .frame(minWidth: 480, minHeight: 440)
#endif
    }

    // MARK: - Private

    var statusText: String {
        switch call.outcome {
        case .running: String(localized: "Running")
        case .completed: String(localized: "Completed")
        case .failed: String(localized: "Failed")
        case .denied: String(localized: "Denied")
        case .skipped: String(localized: "Skipped")
        }
    }

    var usageText: String {
        guard let usage = roundUsage else {
            return String(localized: "Round token usage unavailable")
        }
        return String(localized: "\(usage.promptTokens) prompt, \(usage.completionTokens) completion tokens")
    }

    var inspectText: String {
        [
            "Tool: \(call.name)",
            "Status: \(statusText)",
            "Tool Call ID: \(call.id)",
            "Round: \(roundIndex)",
            "Round Token Usage: \(usageText)",
            "Raw Arguments: \(call.arguments)",
            "Result: \(call.displayResult ?? "")"
        ].joined(separator: "\n")
    }

    func copyToPasteboard(_ text: String) {
#if os(iOS)
        UIPasteboard.general.string = text
#elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
#endif
    }
}

// MARK: - Field

private struct AgentToolInspectField: View {
    // MARK: - Properties

    let title: String
    let value: String
    var monospaced = false

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView([.horizontal, .vertical]) {
                fieldText
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: monospaced ? 220 : nil)
            .payloadFieldStyle()
        }
    }

    @ViewBuilder
    var fieldText: some View {
        if monospaced {
            SyntaxHighlightedCode(code: value)
        } else {
            Text(verbatim: value)
                .font(.caption)
        }
    }
}

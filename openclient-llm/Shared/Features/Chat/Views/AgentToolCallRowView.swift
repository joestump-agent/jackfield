//
//  AgentToolCallRowView.swift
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

struct AgentToolCallRowView: View {
    // MARK: - Properties

    let call: AgentToolCallState
    let roundIndex: Int
    let roundUsage: TokenUsage?
    let showsDebugDetails: Bool
    @State private var isExpanded = false
    @State private var isInspecting = false

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 8 : 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: call.symbolName)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.appAccent)
                        .frame(width: 16)
                    Text(call.displayName)
                        .font(call.showsMonospacedName ? .system(.caption, design: .monospaced) : .caption)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    statusView
                        .frame(width: 16)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(call.displayName), \(statusText)")
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityHint(String(localized: "Shows the arguments and result of this tool call."))
            .toolDescription(call.displayDescription)
            .contextMenu {
                if showsDebugDetails {
                    Button {
                        isInspecting = true
                    } label: {
                        Label(String(localized: "Inspect Tool Call"), systemImage: "info.circle")
                    }
                }
                if let result = call.displayResult {
                    Button {
                        copyToPasteboard(result)
                    } label: {
                        Label(String(localized: "Copy Result"), systemImage: "doc.on.doc")
                    }
                }
            }

            if isExpanded {
                expandedDetails
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .animation(.easeInOut(duration: 0.2), value: call.outcome)
        .sheet(isPresented: $isInspecting) {
            AgentToolInspectView(call: call, roundIndex: roundIndex, roundUsage: roundUsage)
        }
    }

    // MARK: - Private

    @ViewBuilder
    var statusView: some View {
        switch call.outcome {
        case .running:
            ProgressView()
                .controlSize(.small)
        case .completed:
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
        case .denied:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
        case .skipped:
            Image(systemName: "slash.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    var statusText: String {
        switch call.outcome {
        case .running: String(localized: "Running")
        case .completed: String(localized: "Completed")
        case .failed: String(localized: "Failed")
        case .denied: String(localized: "Denied")
        case .skipped: String(localized: "Skipped")
        }
    }

    @ViewBuilder
    var expandedDetails: some View {
        if showsDebugDetails {
            AgentToolPayloadView(title: String(localized: "Tool Call ID"), text: call.displayToolCallId)
            AgentToolPayloadView(
                title: String(localized: "Raw Arguments"),
                text: MCPDisplayText.escapedForCodeDisplay(call.arguments)
            )
        }
        AgentToolPayloadView(title: String(localized: "Arguments"), text: call.formattedArguments)
        if let result = call.formattedResult {
            AgentToolPayloadView(title: String(localized: "Result"), text: result)
        } else {
            Text(String(localized: "Waiting for the result..."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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

// MARK: - Tooltip

private extension View {
    /// Shows a tool description as a tooltip and accessibility hint only when the server published one.
    func toolDescription(_ description: String?) -> some View {
        modifier(ToolDescriptionModifier(description: description))
    }
}

private struct ToolDescriptionModifier: ViewModifier {
    let description: String?

    func body(content: Content) -> some View {
        if let description {
            content.help(description)
        } else {
            content
        }
    }
}

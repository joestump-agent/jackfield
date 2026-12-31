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
                AgentActivityRowHeader(
                    symbolName: call.symbolName,
                    title: call.title,
                    titleFont: call.showsMonospacedTitle ? .system(.caption, design: .monospaced) : .caption,
                    serverIconReference: rowServerIconReference,
                    isActive: call.outcome == .running,
                    isExpanded: isExpanded
                ) {
                    AgentToolOutcomeView(outcome: call.outcome)
                        .frame(width: 16)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(accessibilityName), \(call.outcome.statusText)")
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityHint(call.shellCommand == nil
                ? String(localized: "Shows the arguments and result of this tool call.")
                : String(localized: "Shows the command and output of this tool call."))
            .toolDescription(call.displayDescription)
            .contextMenu {
                if showsDebugDetails {
                    Button {
                        isInspecting = true
                    } label: {
                        Label(String(localized: "Inspect Tool Call"), systemImage: "info.circle")
                    }
                }
                // The copied text is built when it is asked for: the menu is drawn with the row, and rarely opened.
                if call.shellCommand != nil {
                    Button {
                        copyToPasteboard(call.displayCommand)
                    } label: {
                        Label(String(localized: "Copy Command"), systemImage: "terminal")
                    }
                }
                if call.result != nil {
                    if call.shellCommand != nil {
                        Button {
                            copyToPasteboard(call.displayOutput)
                        } label: {
                            Label(String(localized: "Copy Output"), systemImage: "doc.on.doc")
                        }
                    } else {
                        Button {
                            copyToPasteboard(call.displayResult)
                        } label: {
                            Label(String(localized: "Copy Result"), systemImage: "doc.on.doc")
                        }
                    }
                }
            }

            if isExpanded {
                expandedDetails
                    .padding(.horizontal, AgentActivityLayout.horizontalPadding)
                    .padding(.bottom, AgentActivityLayout.verticalPadding)
            }
        }
        .agentActivitySurface()
        .animation(.easeInOut(duration: 0.2), value: call.outcome)
        .sheet(isPresented: $isInspecting) {
            AgentToolInspectView(call: call, roundIndex: roundIndex, roundUsage: roundUsage)
        }
    }

    // MARK: - Private

    var rowServerIconReference: MCPServerIconReference? {
        call.fileOperation == nil ? call.serverIconReference : nil
    }

    /// The tool's name, followed for a shell or file call by what it targeted, which the row shows instead.
    /// A todos call's title already names the tool and its progress.
    var accessibilityName: String {
        if call.shellCommand != nil {
            return "\(call.displayName), \(call.title)"
        }
        if let fileOperation = call.fileOperation {
            return "\(fileOperation.accessibilityName), \(call.title)"
        }
        if call.todosChecklist != nil {
            return call.title
        }
        return call.displayName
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
        if let shellCommand = call.shellCommand, let command = call.displayCommand {
            AgentToolPayloadView(title: String(localized: "Command"), text: command, language: "bash")
            if let otherArguments = shellCommand.otherArguments {
                AgentToolPayloadView(
                    title: String(localized: "Arguments"),
                    text: MCPDisplayText.escapedForCodeDisplay(otherArguments)
                )
            }
            shellOutputDetails
        } else {
            if let checklist = call.todosChecklist {
                AgentTodosChecklistView(items: checklist)
            } else {
                AgentToolPayloadView(title: String(localized: "Arguments"), text: call.formattedArguments)
            }
            if let result = call.formattedResult {
                AgentToolPayloadView(title: String(localized: "Result"), text: result)
            } else {
                waitingForResult
            }
        }
    }

    @ViewBuilder
    var shellOutputDetails: some View {
        if let output = call.displayOutput {
            if output.isEmpty {
                Text(String(localized: "The command printed nothing."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                AgentToolPayloadView(title: String(localized: "Output"), text: output)
            }
        } else {
            waitingForResult
        }
    }

    var waitingForResult: some View {
        Text(String(localized: "Waiting for the result..."))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    func copyToPasteboard(_ text: String?) {
        guard let text else { return }
#if os(iOS)
        UIPasteboard.general.string = text
#elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
#endif
    }
}

// MARK: - Outcome

/// The status symbol of a tool call, or of a group of them.
struct AgentToolOutcomeView: View {
    let outcome: AgentToolCallState.Outcome

    var body: some View {
        switch outcome {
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
}

extension AgentToolCallState.Outcome {
    /// The status assistive technologies read after the row's name.
    var statusText: String {
        switch self {
        case .running: String(localized: "Running")
        case .completed: String(localized: "Completed")
        case .failed: String(localized: "Failed")
        case .denied: String(localized: "Denied")
        case .skipped: String(localized: "Skipped")
        }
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

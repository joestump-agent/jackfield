//
//  AgentToolGroupView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// A run of consecutive tool calls folded into one collapsed row that counts them and shows how
/// they went. Expanding it shows a row per call, each expandable on its own.
struct AgentToolGroupView: View {
    // MARK: - Properties

    let calls: [AgentToolCallState]
    let roundIndex: Int
    let showsDebugDetails: Bool
    let roundUsage: TokenUsage?
    @State private var isExpanded = false

    // MARK: - Init

    init(
        calls: [AgentToolCallState],
        roundIndex: Int,
        showsDebugDetails: Bool,
        roundUsage: TokenUsage? = nil
    ) {
        self.calls = calls
        self.roundIndex = roundIndex
        self.showsDebugDetails = showsDebugDetails
        self.roundUsage = roundUsage
    }

    // MARK: - View

    var body: some View {
        let summary = AgentToolGroupSummary(calls: calls)
        VStack(alignment: .leading, spacing: AgentActivityLayout.rowSpacing) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                AgentActivityRowHeader(
                    symbolName: summary.symbolName,
                    title: summary.title,
                    isActive: summary.outcome == .running,
                    isExpanded: isExpanded
                ) {
                    AgentToolOutcomeView(outcome: summary.outcome)
                        .frame(width: 16)
                }
            }
            .buttonStyle(.plain)
            .agentActivitySurface()
            .accessibilityLabel("\(summary.title), \(summary.outcome.statusText)")
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityHint(String(localized: "Shows each tool call in this group."))

            if isExpanded {
                ForEach(calls) { call in
                    AgentToolCallRowView(
                        call: call,
                        roundIndex: roundIndex,
                        roundUsage: roundUsage,
                        showsDebugDetails: showsDebugDetails
                    )
                }
                .padding(.leading, AgentActivityLayout.horizontalPadding)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: summary.outcome)
    }
}

// MARK: - Summary

/// What a group's collapsed row says about its calls.
struct AgentToolGroupSummary: Equatable {
    // MARK: - Properties

    let title: String
    let symbolName: String
    let outcome: AgentToolCallState.Outcome

    // MARK: - Init

    init(calls: [AgentToolCallState]) {
        let isAllShell = !calls.isEmpty && calls.allSatisfy { $0.shellCommand != nil }
        title = isAllShell
            ? String(localized: "\(calls.count) commands")
            : String(localized: "\(calls.count) tool calls")
        symbolName = isAllShell ? "terminal" : "wrench.and.screwdriver"
        outcome = Self.outcome(of: calls.map(\.outcome))
    }

    // MARK: - Outcome

    /// Running while any call runs. Otherwise the outcome every call shares, failed when any
    /// call failed, and completed when the calls ended in different ways without failing.
    static func outcome(of outcomes: [AgentToolCallState.Outcome]) -> AgentToolCallState.Outcome {
        if outcomes.contains(.running) { return .running }
        if let first = outcomes.first, outcomes.allSatisfy({ $0 == first }) { return first }
        if outcomes.contains(.failed) { return .failed }
        return .completed
    }
}

// MARK: - Previews

#Preview("Tool group") {
    ScrollView {
        VStack(spacing: 16) {
            AgentToolGroupView(
                calls: [
                    AgentToolCallState(
                        id: "call-1",
                        name: "Bash",
                        displayName: "Bash",
                        arguments: #"{"command": "git status -sb", "description": "Show working tree status"}"#,
                        result: #"{"result": "On branch main\n M README.md"}"#,
                        showsMonospacedName: true
                    ),
                    AgentToolCallState(
                        id: "call-2",
                        name: "Bash",
                        displayName: "Bash",
                        arguments: #"{"command": "ls -la"}"#,
                        result: nil,
                        showsMonospacedName: true
                    )
                ],
                roundIndex: 1,
                showsDebugDetails: false
            )
        }
        .padding(16)
    }
    .frame(width: 420)
}

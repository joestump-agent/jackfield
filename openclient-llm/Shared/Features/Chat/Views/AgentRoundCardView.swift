//
//  AgentRoundCardView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The activity feed for one agent round: an optional thinking chip plus call rows and same-tool groups.
struct AgentRoundCardView: View {
    // MARK: - Properties

    let state: AgentRoundCardState

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: AgentActivityLayout.rowSpacing) {
            if let reasoning = state.reasoning, !reasoning.isEmpty {
                AgentRoundThinkingView(reasoning: reasoning)
            }
            ForEach(state.displayRows) { row in
                rowView(row)
            }
            if state.showsDebugDetails {
                debugFooter
            }
        }
        .padding(.leading, ChatTranscriptLayout.activityInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Private

    @ViewBuilder
    private func rowView(_ row: AgentRoundCardState.DisplayRow) -> some View {
        switch row {
        case .call(let call):
            AgentToolCallRowView(
                call: call,
                roundIndex: state.roundIndex,
                roundUsage: state.usage,
                showsDebugDetails: state.showsDebugDetails
            )
        case .group(_, let calls):
            AgentToolGroupView(
                calls: calls,
                roundIndex: state.roundIndex,
                showsDebugDetails: state.showsDebugDetails,
                roundUsage: state.usage
            )
        }
    }

    var debugFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: "ladybug")
                .font(.system(size: 10))
            Text(String(localized: "Round \(state.roundIndex)"))
            if let usage = state.usage {
                Text(String(localized: "\(usage.totalTokens) tokens"))
            } else {
                Text(String(localized: "Round token usage unavailable"))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}

// MARK: - Thinking

private struct AgentRoundThinkingView: View {
    // MARK: - Properties

    let reasoning: String
    @State private var isExpanded = false

    // MARK: - View

    var body: some View {
        // A persisted round's thinking finished before its tool calls ran, so it is never active.
        AgentThinkingRowView(reasoning: reasoning, isActive: false, isExpanded: $isExpanded)
    }
}

// MARK: - Previews

#Preview("Agent round card") {
    ScrollView {
        VStack(spacing: 16) {
            AgentRoundCardView(state: AgentRoundCardState(
                roundIndex: 1,
                reasoning: "The user asked for the weather. I need to look it up first.",
                usage: nil,
                toolCalls: [
                    AgentToolCallState(
                        id: "call-1",
                        name: BuiltInTool.webSearch.rawValue,
                        displayName: BuiltInTool.webSearch.displayName,
                        arguments: #"{"query": "weather Seattle"}"#,
                        result: "Overcast, 12 C"
                    ),
                    AgentToolCallState(
                        id: "call-2",
                        name: BuiltInTool.currentDatetime.rawValue,
                        displayName: BuiltInTool.currentDatetime.displayName,
                        arguments: "{}",
                        result: nil
                    )
                ],
                showsDebugDetails: false
            ))
            AgentRoundCardView(state: AgentRoundCardState(
                roundIndex: 2,
                reasoning: nil,
                usage: TokenUsage(promptTokens: 900, completionTokens: 40),
                toolCalls: [
                    AgentToolCallState(
                        id: "call-3",
                        name: BuiltInTool.saveMemory.rawValue,
                        displayName: BuiltInTool.saveMemory.displayName,
                        arguments: #"{"fact": "Lives in Seattle"}"#,
                        result: "Tool execution was denied by the user. Do not retry this tool."
                    )
                ],
                showsDebugDetails: true
            ))
        }
        .padding(.vertical, 16)
    }
    .frame(width: 420)
}

#Preview("Agent round card, wide") {
    AgentRoundCardView(state: AgentRoundCardState(
        roundIndex: 1,
        reasoning: nil,
        usage: nil,
        toolCalls: [
            AgentToolCallState(
                id: "call-wide",
                name: BuiltInTool.webSearch.rawValue,
                displayName: BuiltInTool.webSearch.displayName,
                arguments: #"{"query": "weather Seattle"}"#,
                result: "Overcast, 12 C"
            )
        ],
        showsDebugDetails: false
    ))
    .padding(16)
    .frame(width: 1200)
}

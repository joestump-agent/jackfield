//
//  AgentRoundCardView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The activity feed for one agent round: an optional thinking chip plus a row per tool call.
struct AgentRoundCardView: View {
    // MARK: - Properties

    let state: AgentRoundCardState

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let reasoning = state.reasoning, !reasoning.isEmpty {
                AgentRoundThinkingView(reasoning: reasoning)
            }
            ForEach(state.toolCalls) { call in
                AgentToolCallRowView(
                    call: call,
                    roundIndex: state.roundIndex,
                    roundUsage: state.usage,
                    showsDebugDetails: state.showsDebugDetails
                )
            }
            if state.showsDebugDetails {
                debugFooter
            }
        }
        .padding(.leading, 38)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Private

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
        DisclosureGroup(isExpanded: $isExpanded) {
            ScrollView {
                Text(reasoning)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
            }
            .frame(maxHeight: 200)
            .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "brain")
                    .font(.system(size: 11))
                Text(String(localized: "Thinking"))
                    .font(.caption)
                    .fontWeight(.medium)
            }
            .foregroundStyle(.secondary)
            .opacity(0.7)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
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

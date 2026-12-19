//
//  AgentRoundCardState.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// One agent completion round: its thinking, its tool calls, and their results.
struct AgentRoundCardState: Equatable {
    // MARK: - Properties

    /// 1-based position of the round within the current user turn.
    let roundIndex: Int
    let reasoning: String?
    /// Token usage of this round's completion. Transient: unavailable after the chat is reopened.
    let usage: TokenUsage?
    let toolCalls: [AgentToolCallState]
    let showsDebugDetails: Bool

    struct Rounds: Equatable {
        let byMessage: [UUID: AgentRoundCardState]
        let countInLatestTurn: Int
    }

    private struct OpenRound {
        let id: UUID
        let reasoning: String?
        let toolCalls: [ToolCall]
    }

    // MARK: - Build

    /// Rebuilds every round from persisted transcript messages, matched by `toolCallId`.
    static func rounds(
        in messages: [ChatMessage],
        usages: [UUID: TokenUsage],
        mcpTools: [String: MCPToolInfo],
        showsDebugDetails: Bool
    ) -> Rounds {
        var rounds: [UUID: AgentRoundCardState] = [:]
        var openRound: OpenRound?
        var results: [String: String] = [:]
        var turnRoundCount = 0

        func closeOpenRound() {
            guard let round = openRound else { return }
            rounds[round.id] = AgentRoundCardState(
                roundIndex: turnRoundCount,
                reasoning: round.reasoning,
                usage: usages[round.id],
                toolCalls: round.toolCalls.map { toolCall in
                    toolCallState(
                        id: toolCall.id,
                        name: toolCall.function.name,
                        arguments: toolCall.function.arguments,
                        result: results[toolCall.id],
                        mcpTools: mcpTools
                    )
                },
                showsDebugDetails: showsDebugDetails
            )
            openRound = nil
        }

        for message in messages {
            switch message.role {
            case .user:
                closeOpenRound()
                turnRoundCount = 0
            case .assistant where !(message.toolCalls?.isEmpty ?? true):
                closeOpenRound()
                turnRoundCount += 1
                results = [:]
                openRound = OpenRound(
                    id: message.id,
                    reasoning: message.reasoningContent,
                    toolCalls: message.toolCalls ?? []
                )
            case .tool:
                if let toolCallId = message.toolCallId,
                   openRound?.toolCalls.contains(where: { $0.id == toolCallId }) == true {
                    results[toolCallId] = message.content
                }
            case .system, .assistant:
                closeOpenRound()
            }
        }
        closeOpenRound()
        return Rounds(byMessage: rounds, countInLatestTurn: turnRoundCount)
    }

    /// The round that is executing now, before its transcript is appended.
    static func live(
        from calls: [AgentLiveToolCall],
        roundIndex: Int,
        usage: TokenUsage?,
        mcpTools: [String: MCPToolInfo],
        showsDebugDetails: Bool
    ) -> AgentRoundCardState? {
        guard !calls.isEmpty else { return nil }
        return AgentRoundCardState(
            roundIndex: roundIndex,
            reasoning: nil,
            usage: usage,
            toolCalls: calls.map { call in
                toolCallState(
                    id: call.toolCall.id,
                    name: call.toolCall.function.name,
                    arguments: call.toolCall.function.arguments,
                    result: call.result,
                    mcpTools: mcpTools
                )
            },
            showsDebugDetails: showsDebugDetails
        )
    }

    // MARK: - Private

    private static func toolCallState(
        id: String,
        name: String,
        arguments: String,
        result: String?,
        mcpTools: [String: MCPToolInfo]
    ) -> AgentToolCallState {
        if let builtIn = BuiltInTool(rawValue: name) {
            return AgentToolCallState(
                id: id,
                name: name,
                displayName: builtIn.displayName,
                arguments: arguments,
                result: result
            )
        }
        if name == MCPToolSearchTool.name {
            return AgentToolCallState(
                id: id,
                name: name,
                displayName: String(localized: "Search MCP Tools"),
                arguments: arguments,
                result: result
            )
        }
        let mcpTool = mcpTools[name]
        return AgentToolCallState(
            id: id,
            name: name,
            displayName: mcpTool?.chatDisplayName
                ?? MCPDisplayText.sanitize(name, fallback: String(localized: "External tool"), maximumLength: 160),
            arguments: arguments,
            result: result,
            showsMonospacedName: mcpTool?.hasDisplayTitle != true,
            displayDescription: mcpTool?.displayDescription,
            serverIconReference: mcpTool?.serverIconReference
        )
    }
}

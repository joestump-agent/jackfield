//
//  ChatMessageListState.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct ChatMessageListState: Equatable {
    let messages: [ChatMessage]
    let selectedModel: LLMModel?
    let canAttachImages: Bool
    let blocksRemoteImages: Bool
    let conversationStarters: [ConversationStarter]
    let isStreaming: Bool
    var speechPlayback: ChatSpeechPlayback
    let generatingMessageID: UUID?
    let hasTTS: Bool
    let showTokenUsage: Bool
    let isRunningTool: Bool
    let agentRounds: [UUID: AgentRoundCardState]
    let liveAgentRound: AgentRoundCardState?
    let canFork: Bool
    let canRetryInterruptedResponse: Bool
    let scrollSnapshot: ChatScrollState.Snapshot
    /// Top spacing of each item the list renders, keyed by message ID.
    let itemSpacing: [UUID: ItemSpacing]

    /// Spacing between unrelated list items, such as two messages.
    static let messageSpacing: CGFloat = 16

    /// The top spacing of the items the list renders for one message, in render order.
    struct ItemSpacing: Equatable {
        var liveRound: CGFloat = 0
        var round: CGFloat = 0
        var bubble: CGFloat = 0
    }

    init(loadedState: ChatViewModel.LoadedState, activeID: UUID? = nil) {
        let lastMessageId = loadedState.messages.last?.id
        let mcpTools = loadedState.availableMCPTools.reduce(into: [:]) { tools, tool in
            tools[tool.prefixedName] = tool
        }
        let builtRounds = AgentRoundCardState.rounds(
            in: loadedState.messages,
            usages: loadedState.agentRoundUsages,
            mcpTools: mcpTools,
            showsDebugDetails: loadedState.showAgentDebugDetails
        )
        let rounds = builtRounds.byMessage
        agentRounds = rounds
        liveAgentRound = AgentRoundCardState.live(
            from: loadedState.liveAgentToolCalls,
            roundIndex: builtRounds.countInLatestTurn + 1,
            usage: loadedState.pendingAgentRoundUsage,
            mcpTools: mcpTools,
            showsDebugDetails: loadedState.showAgentDebugDetails
        )
        messages = loadedState.messages.filter { message in
            guard message.role != .tool else { return false }
            if rounds[message.id] != nil { return true }
            let isEmptyAssistant = message.role == .assistant
                && (message.toolCalls?.isEmpty ?? true)
                && message.content.isEmpty
                && (message.reasoningContent ?? "").isEmpty
                && message.attachments.isEmpty
            return !isEmptyAssistant || message.isInterruptedResponse
                || (loadedState.isStreaming && message.id == lastMessageId)
        }
        selectedModel = loadedState.selectedModel
        canAttachImages = loadedState.canAttachImages
        blocksRemoteImages = loadedState.awaitingModelSelection
        conversationStarters = loadedState.conversationStarters
        isStreaming = loadedState.isStreaming
        speechPlayback = loadedState.speechPlayback
        generatingMessageID = loadedState.generatingMessageID(activeID: activeID)
        hasTTS = loadedState.ttsModelId != nil
        showTokenUsage = loadedState.showTokenUsage
        isRunningTool = !loadedState.activeToolCallIds.isEmpty
        canFork = loadedState.conversation != nil
        canRetryInterruptedResponse = loadedState.canRetryInterruptedResponse
        scrollSnapshot = ChatScrollState.Snapshot(loadedState: loadedState)
        let lastVisible = messages.last
        itemSpacing = Self.itemSpacing(
            messages: messages,
            roundMessageIDs: Set(rounds.keys),
            liveRoundMessageID: liveAgentRound != nil && loadedState.isStreaming && lastVisible?.role == .assistant
                ? lastVisible?.id : nil
        )
    }

    // MARK: - Spacing

    /// Adjacent activity rows keep the in-card row spacing, so a round card followed by another card, or by a
    /// message that opens with its Thinking row, reads as one feed. Every other pair uses `messageSpacing`.
    static func itemSpacing(
        messages: [ChatMessage],
        roundMessageIDs: Set<UUID>,
        liveRoundMessageID: UUID?
    ) -> [UUID: ItemSpacing] {
        var spacing: [UUID: ItemSpacing] = [:]
        // `nil` until the first item, which needs no top spacing.
        var previousEndsWithActivity: Bool?

        func gap(startsWithActivity: Bool) -> CGFloat {
            guard let previousEndsWithActivity else { return 0 }
            return previousEndsWithActivity && startsWithActivity ? AgentActivityLayout.rowSpacing : messageSpacing
        }

        for message in messages {
            var item = ItemSpacing()
            if message.id == liveRoundMessageID {
                item.liveRound = gap(startsWithActivity: true)
                previousEndsWithActivity = true
            }
            if roundMessageIDs.contains(message.id) {
                item.round = gap(startsWithActivity: true)
                previousEndsWithActivity = true
            } else {
                let opensWithThinking = message.role != .user && !(message.reasoningContent ?? "").isEmpty
                item.bubble = gap(startsWithActivity: opensWithThinking)
                previousEndsWithActivity = false
            }
            spacing[message.id] = item
        }
        return spacing
    }
}

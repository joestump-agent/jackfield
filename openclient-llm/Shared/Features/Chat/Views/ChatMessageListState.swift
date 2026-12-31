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
    /// The transcript as the shared chat transcript shows it, in order.
    let items: [ChatTranscriptItem<ChatMessage>]

    init(
        loadedState: ChatViewModel.LoadedState,
        activeID: UUID? = nil,
        callStates: AgentToolCallStateCache = AgentToolCallStateCache()
    ) {
        let lastMessageId = loadedState.messages.last?.id
        let mcpTools = loadedState.availableMCPTools.reduce(into: [:]) { tools, tool in
            tools[tool.prefixedName] = tool
        }
        let (builtRounds, liveRound) = callStates.pass {
            let builtRounds = AgentRoundCardState.rounds(
                in: loadedState.messages,
                usages: loadedState.agentRoundUsages,
                mcpTools: mcpTools,
                showsDebugDetails: loadedState.showAgentDebugDetails,
                callStates: callStates
            )
            let liveRound = AgentRoundCardState.live(
                from: loadedState.liveAgentToolCalls,
                roundIndex: builtRounds.countInLatestTurn + 1,
                usage: loadedState.pendingAgentRoundUsage,
                mcpTools: mcpTools,
                showsDebugDetails: loadedState.showAgentDebugDetails,
                callStates: callStates
            )
            return (builtRounds, liveRound)
        }
        let rounds = builtRounds.byMessage
        agentRounds = rounds
        liveAgentRound = liveRound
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
        items = Self.items(messages: messages, rounds: rounds, liveRound: liveAgentRound, isStreaming: isStreaming)
    }

    // MARK: - Transcript

    /// The messages as transcript items, in order: the live round of the streaming reply ahead of it, a persisted
    /// round card in place of the tool-call message it was built from, and every other message the list renders.
    static func items(
        messages: [ChatMessage],
        rounds: [UUID: AgentRoundCardState],
        liveRound: AgentRoundCardState?,
        isStreaming: Bool
    ) -> [ChatTranscriptItem<ChatMessage>] {
        let lastMessageID = messages.last?.id
        var items: [ChatTranscriptItem<ChatMessage>] = []
        for message in messages {
            let id = message.id.uuidString
            let isStreamingMessage = isStreaming && message.id == lastMessageID && message.role == .assistant
            if isStreamingMessage, let liveRound {
                items.append(.round(id: "\(id)/live-round", liveRound))
            }
            if let round = rounds[message.id] {
                items.append(.round(id: id, round))
            } else if shouldRender(message, isStreaming: isStreamingMessage) {
                let opensWithThinking = message.role != .user && !(message.reasoningContent ?? "").isEmpty
                items.append(.message(id: id, message, opensWithActivity: opensWithThinking))
            }
        }
        return items
    }

    /// Whether the list renders a message. An empty assistant message renders only while it streams or once it was
    /// interrupted, so the interruption stays visible.
    static func shouldRender(_ message: ChatMessage, isStreaming: Bool) -> Bool {
        let isEmptyAssistant = message.role == .assistant
            && message.content.isEmpty
            && (message.reasoningContent ?? "").isEmpty
            && message.attachments.isEmpty
            && (message.toolCalls?.isEmpty ?? true)
        return !isEmptyAssistant || isStreaming || message.isInterruptedResponse
    }

    /// The date of the first message in view, given the ids of the items in view.
    func visibleDate(_ visibleIDs: [String]) -> Date? {
        let visible = Set(visibleIDs)
        return messages.first { visible.contains($0.id.uuidString) }?.timestamp
    }
}

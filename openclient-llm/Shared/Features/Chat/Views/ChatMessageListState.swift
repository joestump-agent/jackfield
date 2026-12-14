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
    let deviceChatID: UUID?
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

    init(loadedState: ChatViewModel.LoadedState, activeID: UUID? = nil) {
        let lastMessageId = loadedState.messages.last?.id
        let mcpDisplayNames = loadedState.availableMCPTools.reduce(into: [:]) { names, tool in
            names[tool.prefixedName] = tool.displayName
        }
        let builtRounds = AgentRoundCardState.rounds(
            in: loadedState.messages,
            usages: loadedState.agentRoundUsages,
            mcpDisplayNames: mcpDisplayNames,
            showsDebugDetails: loadedState.showAgentDebugDetails
        )
        let rounds = builtRounds.byMessage
        agentRounds = rounds
        liveAgentRound = AgentRoundCardState.live(
            from: loadedState.liveAgentToolCalls,
            roundIndex: builtRounds.countInLatestTurn + 1,
            usage: loadedState.pendingAgentRoundUsage,
            mcpDisplayNames: mcpDisplayNames,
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
        deviceChatID = loadedState.isDeviceChat ? loadedState.chatID : nil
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
    }
}

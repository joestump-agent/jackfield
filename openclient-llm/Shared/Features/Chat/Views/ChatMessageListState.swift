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

    /// The reply as it was when the reader began to scroll, which its row shows until they stop. `nil` while the row
    /// follows the live reply.
    var frozenReply: ChatLiveReply.Snapshot?

    init(
        loadedState: ChatViewModel.LoadedState,
        activeID: UUID? = nil,
        builder: ChatTranscriptBuilder = ChatTranscriptBuilder()
    ) {
        let content = builder.content(for: ChatTranscriptContent.Source(loadedState: loadedState))
        messages = content.messages
        agentRounds = content.agentRounds
        liveAgentRound = content.liveAgentRound
        items = content.items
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
    }

    // MARK: - Transcript

    /// The messages as transcript items, in order: the live round of the streaming reply ahead of it, a persisted
    /// round card in place of the tool-call message it was built from, and every other message the list renders.
    static func items(
        messages: [ChatMessage],
        rounds: [UUID: AgentRoundCardState],
        liveRound: AgentRoundCardState?,
        isStreaming: Bool,
        notices: [AgentTranscriptNotice] = []
    ) -> [ChatTranscriptItem<ChatMessage>] {
        let lastMessageID = messages.last?.id
        var items: [ChatTranscriptItem<ChatMessage>] = []
        var messageIDs: Set<UUID> = []
        for message in messages {
            messageIDs.insert(message.id)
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
            items.append(contentsOf: notices.filter { $0.afterMessageID == message.id }.map { noticeItem($0) })
        }
        let unanchoredNotices = notices.filter { notice in
            guard let anchor = notice.afterMessageID else { return true }
            return !messageIDs.contains(anchor)
        }
        items.append(contentsOf: unanchoredNotices.map { noticeItem($0) })
        return items
    }

    private static func noticeItem(_ notice: AgentTranscriptNotice) -> ChatTranscriptItem<ChatMessage> {
        .notice(id: notice.id.uuidString, text: notice.text, symbolName: notice.symbolName)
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

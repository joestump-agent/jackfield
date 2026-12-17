//
//  ChatView+Messages.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension ChatView {
    // MARK: - Messages List

    func messagesList(_ state: ChatMessageListState) -> some View {
        let tipMessageId = state.messages.last {
            $0.role == .assistant && !$0.content.isEmpty && ($0.toolCalls?.isEmpty ?? true)
        }?.id
        let lastMessageId = state.messages.last?.id
        let canReattachImages = !state.isStreaming && state.canAttachImages

        return ChatTranscriptList(items: state.items) { _, message in
            let isLast = message.id == lastMessageId
            let isStreamingMsg = state.isStreaming && isLast && message.role == .assistant
            let tracksLayout = isLast || message.role == .user
            MessageBubbleView(
                message: message,
                blocksRemoteImages: state.blocksRemoteImages,
                isStreaming: isStreamingMsg,
                speechPlayback: state.speechPlayback.messageID == message.id ? state.speechPlayback : .idle,
                hasTTS: state.hasTTS && state.generatingMessageID != message.id,
                showTokenUsage: state.showTokenUsage,
                isLastMessage: isLast,
                isInterruptedRetryEnabled: state.canRetryInterruptedResponse,
                isRunningTool: isLast && state.isRunningTool,
                showsMessageActionsTip: message.id == tipMessageId && !state.isStreaming,
                onSpeakTapped: { viewModel.send(.speakMessageTapped(message)) },
                onStopSpeakingTapped: { viewModel.send(.stopSpeakingTapped(message.id)) },
                onPauseSpeakingTapped: { viewModel.send(.pauseSpeakingTapped(message.id)) },
                onResumeSpeakingTapped: { viewModel.send(.resumeSpeakingTapped(message.id)) },
                onEditTapped: message.role == .user && state.selectedModel != nil ? { edit(message) } : nil,
                onRegenerateTapped: (message.role == .assistant && isLast && state.selectedModel != nil) ? {
                    regenerateResponse(for: message)
                } : nil,
                onForkTapped: state.canFork ? {
                    viewModel.send(.forkFromMessage(message.id))
                } : nil,
                onFavouriteTapped: { viewModel.send(.toggleFavourite(message.id)) },
                onImageReattached: canReattachImages ? {
                    viewModel.send(.imageReattached(messageId: message.id, attachmentId: $0))
                } : nil,
                onLayoutChanged: tracksLayout ? { renderedMessageRevision += 1 } : nil
            )
        }
        .chatTranscriptColumn()
    }

    private func edit(_ message: ChatMessage) {
        guard case .loaded = viewModel.state else { return }
        editingMessage = message
        editingMessageText = message.content
    }

    func shouldRenderMessage(_ message: ChatMessage, isStreaming: Bool) -> Bool {
        ChatMessageListState.shouldRender(message, isStreaming: isStreaming)
    }

    private func regenerateResponse(for message: ChatMessage) {
        if message.isInterruptedResponse {
            viewModel.send(.retryInterruptedResponse(message.id))
        } else {
            viewModel.send(.regenerateLastResponse)
        }
    }

    func handleSend() {
        viewModel.send(.sendTapped)
        showActions = false
    }
}

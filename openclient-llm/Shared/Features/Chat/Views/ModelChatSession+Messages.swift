//
//  ModelChatSession+Messages.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

// MARK: - Messages

extension ModelChatSession {
    /// The transcript's rows as the message list shows them, with the message actions a model
    /// chat supports.
    func messagesList(_ state: ChatMessageListState) -> some View {
        let tipMessageId = state.messages.last {
            $0.role == .assistant && !$0.content.isEmpty && ($0.toolCalls?.isEmpty ?? true)
        }?.id
        return ChatTranscriptList(items: state.items) { _, message in
            self.row(for: message, in: state, showsTip: message.id == tipMessageId).equatable()
        }
        .chatTranscriptColumn()
        .environment(\.renderedMarkdownCache, viewModel.isPrivateChat ? privateMarkdownCache : .shared)
    }

    func row(for message: ChatMessage, in state: ChatMessageListState, showsTip: Bool) -> ChatMessageRow {
        let isLast = message.id == state.messages.last?.id
        let isStreaming = state.isStreaming && isLast && message.role == .assistant
        let hasModel = state.selectedModel != nil
        return ChatMessageRow(
            content: ChatMessageRow.Content(
                message: isStreaming ? state.frozenReply.map(message.showing) ?? message : message,
                blocksRemoteImages: state.blocksRemoteImages,
                isStreaming: isStreaming,
                speechPlayback: state.speechPlayback.messageID == message.id ? state.speechPlayback : .idle,
                hasTTS: state.hasTTS && state.generatingMessageID != message.id,
                showTokenUsage: state.showTokenUsage,
                isLastMessage: isLast,
                isInterruptedRetryEnabled: state.canRetryInterruptedResponse,
                isRunningTool: isLast && state.isRunningTool,
                showsMessageActionsTip: showsTip && !state.isStreaming,
                canEdit: message.role == .user && hasModel,
                canRegenerate: message.role == .assistant && isLast && hasModel,
                canFork: state.canFork,
                canReattachImages: !state.isStreaming && state.canAttachImages,
                tracksLayout: isLast || message.role == .user
            ),
            liveReply: isStreaming && state.frozenReply == nil ? viewModel.liveReply : nil,
            actions: self
        )
    }
}

// MARK: - ChatMessageActions

extension ModelChatSession: ChatMessageActions {
    func speak(_ message: ChatMessage) {
        viewModel.send(.speakMessageTapped(message))
    }

    func stopSpeaking(_ messageID: UUID) {
        viewModel.send(.stopSpeakingTapped(messageID))
    }

    func pauseSpeaking(_ messageID: UUID) {
        viewModel.send(.pauseSpeakingTapped(messageID))
    }

    func resumeSpeaking(_ messageID: UUID) {
        viewModel.send(.resumeSpeakingTapped(messageID))
    }

    func edit(_ message: ChatMessage) {
        guard case .loaded = viewModel.state else { return }
        editingMessage = message
        editingMessageText = message.content
    }

    func regenerate(_ message: ChatMessage) {
        if message.isInterruptedResponse {
            viewModel.send(.retryInterruptedResponse(message.id))
        } else {
            viewModel.send(.regenerateLastResponse)
        }
    }

    func fork(from messageID: UUID) {
        viewModel.send(.forkFromMessage(messageID))
    }

    func toggleFavourite(_ messageID: UUID) {
        viewModel.send(.toggleFavourite(messageID))
    }

    func reattachImage(_ attachmentID: UUID, of messageID: UUID) {
        viewModel.send(.imageReattached(messageId: messageID, attachmentId: attachmentID))
    }

    func rowLayoutChanged() {
        renderedMessageRevision += 1
    }
}

//
//  ChatMessageRow.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

// MARK: - ChatMessageActions

/// What the rows of a chat can do to it. A chat has one, which lives as long as the chat, so that a row can tell it
/// has not changed; a closure per action would be a new value every time the transcript is drawn.
protocol ChatMessageActions: AnyObject {
    func speak(_ message: ChatMessage)
    func stopSpeaking(_ messageID: UUID)
    func pauseSpeaking(_ messageID: UUID)
    func resumeSpeaking(_ messageID: UUID)
    func edit(_ message: ChatMessage)
    func regenerate(_ message: ChatMessage)
    func fork(from messageID: UUID)
    func toggleFavourite(_ messageID: UUID)
    func reattachImage(_ attachmentID: UUID, of messageID: UUID)
    /// The row's rendered layout changed after it arrived, so a followed bottom has to be brought back into view.
    func rowLayoutChanged()
}

// MARK: - ChatMessageRow

/// A message of a transcript, drawn again only when what it shows changes. Whatever the row draws has to be part of
/// `Content`, or come from the live reply: a row that leaves something out goes stale.
struct ChatMessageRow: View, Equatable {
    // MARK: - Properties

    struct Content: Equatable {
        var message: ChatMessage
        var blocksRemoteImages = false
        var isStreaming = false
        var speechPlayback: ChatSpeechPlayback = .idle
        var hasTTS = false
        var showTokenUsage = true
        var isLastMessage = false
        var isInterruptedRetryEnabled = true
        var isRunningTool = false
        var showsMessageActionsTip = false
        var canEdit = false
        var canRegenerate = false
        var canFork = false
        var canReattachImages = false
        var tracksLayout = false
    }

    let content: Content
    /// The reply streaming into this row, `nil` for every other row. The row reads its text here, so streamed text
    /// draws this row again and no other.
    var liveReply: ChatLiveReply?
    let actions: any ChatMessageActions

    static func == (lhs: ChatMessageRow, rhs: ChatMessageRow) -> Bool {
        lhs.content == rhs.content && lhs.liveReply === rhs.liveReply && lhs.actions === rhs.actions
    }

    // MARK: - View

    var body: some View {
        let actions = actions
        let message = liveReply.map { content.message.showing($0.snapshot) } ?? content.message
        MessageBubbleView(
            message: message,
            blocksRemoteImages: content.blocksRemoteImages,
            isStreaming: content.isStreaming,
            speechPlayback: content.speechPlayback,
            hasTTS: content.hasTTS,
            showTokenUsage: content.showTokenUsage,
            isLastMessage: content.isLastMessage,
            isInterruptedRetryEnabled: content.isInterruptedRetryEnabled,
            isRunningTool: content.isRunningTool,
            showsMessageActionsTip: content.showsMessageActionsTip,
            onSpeakTapped: { actions.speak(message) },
            onStopSpeakingTapped: { actions.stopSpeaking(message.id) },
            onPauseSpeakingTapped: { actions.pauseSpeaking(message.id) },
            onResumeSpeakingTapped: { actions.resumeSpeaking(message.id) },
            onEditTapped: content.canEdit ? { actions.edit(message) } : nil,
            onRegenerateTapped: content.canRegenerate ? { actions.regenerate(message) } : nil,
            onForkTapped: content.canFork ? { actions.fork(from: message.id) } : nil,
            onFavouriteTapped: { actions.toggleFavourite(message.id) },
            onImageReattached: content.canReattachImages ? { actions.reattachImage($0, of: message.id) } : nil,
            onLayoutChanged: content.tracksLayout ? { actions.rowLayoutChanged() } : nil
        )
    }
}

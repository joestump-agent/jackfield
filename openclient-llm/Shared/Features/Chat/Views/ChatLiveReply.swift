//
//  ChatLiveReply.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The reply that is streaming into a transcript, while the rest of the transcript holds still.
///
/// Streamed text arrives every 50 ms and grows one row. Holding it here rather than in the transcript means only what
/// reads it is drawn again: the live row, and the modifier that keeps a followed bottom in view. Everything else reads
/// the settled transcript, which takes the text over whenever something other than text changes. A chat provider names
/// the reply by the id of its `ChatTranscriptItem`.
@Observable
final class ChatLiveReply {
    // MARK: - Properties

    struct Text: Equatable {
        var content = ""
        var reasoning: String?

        var hasReasoning: Bool { !(reasoning ?? "").isEmpty }
    }

    /// A reply at one moment, for a reader who scrolls while it streams.
    struct Snapshot: Equatable {
        let itemID: String?
        let text: Text
    }

    /// The transcript item the reply is, `nil` while nothing streams.
    private(set) var itemID: String?
    /// The whole reply so far, including what the settled transcript already has of it.
    private(set) var text = Text()
    /// Grows with every addition, for a followed bottom to scroll on. It never starts over.
    private(set) var revision = 0

    var snapshot: Snapshot { Snapshot(itemID: itemID, text: text) }

    // MARK: - Updates

    /// Matches the reply to the settled transcript: the item that streams, `nil` once none does, and its text there.
    func settle(itemID: String?, text: Text) {
        if self.itemID != itemID { self.itemID = itemID }
        if self.text != text { self.text = text }
    }

    /// Adds streamed text to the reply.
    func append(_ updates: [StreamingTextUpdate]) {
        guard itemID != nil, !updates.isEmpty else { return }
        var text = text
        for update in updates {
            switch update {
            case .token(let token): text.content += token
            case .reasoning(let token): text.reasoning = (text.reasoning ?? "") + token
            }
        }
        self.text = text
        revision += 1
    }
}

extension ChatLiveReply {
    /// Matches the reply to a model chat's state, where the last message streams.
    func settle(on state: ChatViewModel.State) {
        guard case .loaded(let loadedState) = state, let message = loadedState.streamingMessage else {
            return settle(itemID: nil, text: Text())
        }
        settle(
            itemID: message.id.uuidString,
            text: Text(content: message.content, reasoning: message.reasoningContent)
        )
    }
}

extension ChatViewModel.LoadedState {
    /// The assistant message a response is streaming into.
    var streamingMessage: ChatMessage? {
        guard isStreaming, let message = messages.last, message.role == .assistant else { return nil }
        return message
    }
}

extension ChatMessage {
    /// The message with the text of `reply`, when it is the message the reply is of.
    func showing(_ reply: ChatLiveReply.Snapshot) -> ChatMessage {
        guard reply.itemID == id.uuidString else { return self }
        var message = self
        message.content = reply.text.content
        message.reasoningContent = reply.text.reasoning
        return message
    }
}

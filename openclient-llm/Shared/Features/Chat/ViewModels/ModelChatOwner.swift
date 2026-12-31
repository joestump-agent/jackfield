//
//  ModelChatOwner.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The model chat the root shows, made once each time one is opened.
///
/// A view asks for the chat while it renders, and it renders far more often than a chat is opened,
/// so the chat is made here rather than in the view's initializer. Only the chat on the root is
/// kept: a model chat ends when another chat takes the root, and reopening it makes a new one from
/// the conversation the history holds by then. Agent chats go on off screen, so they have an owner
/// of their own, `A2AOpenChatsViewModel`.
@MainActor
final class ModelChatOwner {
    // MARK: - Types

    /// What makes one opening of a chat different from another.
    struct Opening: Equatable {
        /// The conversation opened, or `nil` for the private chat.
        let conversationID: UUID?
        /// Whether the chat is in the compact layout. The two layouts mount different views, and
        /// the one left behind says it disappeared once the other is up. With one chat between
        /// them, that would cancel the load the new view had just started.
        let isCompact: Bool
    }

    /// What a chat is made from the first time its opening is asked for.
    struct Request {
        let conversation: Conversation?
        let initialFolderID: UUID?
        let isPrivateChat: Bool
    }

    typealias MakeChat = @MainActor (Request) -> ChatViewModel

    // MARK: - Properties

    private let makeChat: MakeChat
    private var current: (opening: Opening, chat: ModelChatSession)?

    // MARK: - Init

    init(makeChat: @escaping MakeChat = { request in
        ChatViewModel(
            conversation: request.conversation,
            initialFolderID: request.initialFolderID,
            isPrivateChat: request.isPrivateChat
        )
    }) {
        self.makeChat = makeChat
    }

    // MARK: - Public

    /// The chat of `opening`: the one made before while it stays on the root, or a new one.
    func chat(for opening: Opening, _ request: Request) -> ModelChatSession {
        if let current, current.opening == opening { return current.chat }
        let chat = ModelChatSession(makeChat(request))
        current = (opening, chat)
        return chat
    }

    /// Lets the chat go when something else takes the root. The view that shows it keeps it until
    /// that view is gone.
    func release() {
        current = nil
    }
}

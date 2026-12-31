//
//  ConversationOverview.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// What a chat and its summary can both be asked: which revision of which chat this is, and whom
/// the chat talks to.
nonisolated protocol ConversationIdentity {
    var id: UUID { get }
    var modelId: String { get }
    var updatedAt: Date { get }
}

nonisolated extension Conversation: ConversationIdentity {}

/// What the widgets show of a chat. It holds no messages, so keeping one for every chat costs
/// little, and it cannot be saved in place of the chat.
nonisolated struct ConversationOverview: ConversationIdentity, Identifiable, Equatable, Sendable {
    // MARK: - Properties

    /// The widgets show the preview on two lines at most.
    static let previewLength = 200

    let id: UUID
    let title: String
    let modelId: String
    let preview: String
    let isPinned: Bool
    let tagNames: [String]
    let updatedAt: Date

    // MARK: - Init

    init(_ conversation: Conversation) {
        id = conversation.id
        title = conversation.title
        modelId = conversation.modelId
        preview = Self.preview(of: conversation)
        isPinned = conversation.isPinned
        tagNames = conversation.tags.map(\.name)
        updatedAt = conversation.updatedAt
    }

    /// An agent chat previews its last message that says something: the agent's reply or the
    /// user's words, not the tool result a mirrored transcript often ends on.
    private static func preview(of conversation: Conversation) -> String {
        let message = conversation.isAgentChat
            ? conversation.messages.last { $0.role != .tool && !$0.content.allSatisfy(\.isWhitespace) }
            : conversation.messages.last
        guard let message else { return "" }
        return message.content.drop(while: \.isWhitespace).prefix(previewLength)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

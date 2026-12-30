//
//  ConversationListView+Export.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension ConversationListView {
    // MARK: - Export

    func conversationTitle(_ conversation: Conversation) -> String {
        if !conversation.title.isEmpty {
            return conversation.title
        }
        if let firstUserMessage = conversation.messages.first(where: { $0.role == .user }) {
            let preview = firstUserMessage.content.prefix(50)
            return preview.count < firstUserMessage.content.count
            ? "\(preview)..."
            : String(preview)
        }
        return String(localized: "New Chat")
    }

    func exportFile(for conversation: Conversation) -> ConversationExportFile {
        ConversationExportFile(
            conversation: conversation,
            agentBindings: viewModel.agentBindings[conversation.id].map { [$0] } ?? [],
            title: conversationTitle(conversation)
        )
    }
}

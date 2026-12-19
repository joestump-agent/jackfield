//
//  ConversationListView+NewChatMenu.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension ConversationListView {
    // MARK: - New Chat

    /// New Chat in the history's toolbar. It opens a chat with the last target used; private is
    /// a toggle in the chat itself, so the history offers no separate private entry.
    var newChatToolbarMenu: some View {
        Button {
            viewModel.send(.newConversationTapped)
        } label: {
            Image(systemName: "square.and.pencil")
        }
        .help(String(localized: "New Chat"))
        .accessibilityLabel(String(localized: "New Chat"))
        .keyboardShortcut("n", modifiers: .command)
    }
}

//
//  ChatView+Scroll.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension ChatView {
    func messagesScrollView(_ messageListState: ChatMessageListState) -> some View {
        ChatTranscriptScrollView(
            value: messageListState,
            snapshot: messageListState.scrollSnapshot,
            scrollToItemID: $scrollToMessageId,
            renderedRevision: renderedMessageRevision,
            visibleDate: { state, visibleIDs in state.visibleDate(visibleIDs) },
            refreshFrozen: { frozen, live in
                var state = frozen
                state.speechPlayback = live.speechPlayback
                return state
            },
            content: { state in
                if state.messages.isEmpty {
                    ChatEmptyStateView(
                        selectedModel: state.selectedModel,
                        conversationStarters: state.conversationStarters,
                        isPrivateChat: isPrivateChat,
                        onSuggestionTapped: { viewModel.send(.suggestionTapped($0)) }
                    )
                } else {
                    messagesList(state)
                }
            }
        )
    }
}

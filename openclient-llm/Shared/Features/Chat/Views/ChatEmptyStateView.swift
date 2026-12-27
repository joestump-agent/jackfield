//
//  ChatEmptyStateView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

struct ChatEmptyStateView: View {
    // MARK: - Properties

    var selectedModel: LLMModel?
    let conversationStarters: [ConversationStarter]
    var isPrivateChat: Bool = false
    var isAgentChat: Bool = false
    var isCustomizationModelSet: Bool = true
    var onSuggestionTapped: (String) -> Void
    var onRefreshStarters: (() -> Void)?
    var onCustomizationSettingsTapped: (() -> Void)? = nil

    var showsCustomizationNotice: Bool {
        !isPrivateChat && !isCustomizationModelSet
    }

    var showsStarterGrid: Bool {
        (selectedModel != nil || isAgentChat) && !isPrivateChat &&
            isCustomizationModelSet && !conversationStarters.isEmpty
    }

    var showsRefreshStarters: Bool {
        showsStarterGrid && onRefreshStarters != nil
    }

    // MARK: - View

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: isPrivateChat ? "lock.fill" : "sparkles")
                .font(.system(size: 44))
                .foregroundStyle(Color.appAccent)
                .frame(width: 80, height: 80)
                .glassEffect(.regular, in: .circle)

            VStack(spacing: 8) {
                Text(isPrivateChat ? String(localized: "Private Chat") : String(localized: "How can I help you?"))
                .font(.poppins(.semiBold, size: 22, relativeTo: .title2))

                if isPrivateChat {
                    Text(String(localized: "This chat is not saved or added to memory."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if selectedModel == nil && !isAgentChat {
                    Text(
                        String(
                            localized:
                                "Select a model to start chatting"
                        )
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }

            if showsCustomizationNotice {
                customizationNotice
            }

            if showsStarterGrid {
                suggestionChipsGrid
                if showsRefreshStarters, let onRefreshStarters {
                    Button {
                        onRefreshStarters()
                    } label: {
                        Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Refresh starters"))
                }
            }

            Spacer()
        }
        .frame(maxWidth: 400)
        .frame(maxWidth: .infinity)
        .padding()
    }
}

// MARK: - Private

private extension ChatEmptyStateView {
    var customizationNotice: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "Customization is off"), systemImage: "info.circle")
                .font(.subheadline.weight(.semibold))
            Text(
                String(
                    localized:
                        "A customization model writes titles, tags and projects and suggests starters."
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            Button(String(localized: "Open Customization Settings")) {
                onCustomizationSettingsTapped?()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding()
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    var suggestionChipsGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible()),
                GridItem(.flexible()),
            ],
            spacing: 12
        ) {
            ForEach(conversationStarters) { starter in
                Button {
                    onSuggestionTapped(starter.text)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: starter.icon)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(starter.text)
                            .font(.subheadline)
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .glassEffect(
                    .regular.interactive(),
                    in: .rect(cornerRadius: 14)
                )
            }
        }
    }
}

#Preview("No customization model") {
    ChatEmptyStateView(
        selectedModel: nil,
        conversationStarters: [],
        isCustomizationModelSet: false,
        onSuggestionTapped: { _ in }
    )
}

#Preview("Customization model") {
    ChatEmptyStateView(
        selectedModel: LLMModel(id: "chat-model"),
        conversationStarters: [
            ConversationStarter(icon: "lightbulb", text: "Explain a complex topic simply"),
            ConversationStarter(icon: "pencil.and.outline", text: "Write a creative story"),
        ],
        isCustomizationModelSet: true,
        onSuggestionTapped: { _ in },
        onRefreshStarters: {}
    )
}

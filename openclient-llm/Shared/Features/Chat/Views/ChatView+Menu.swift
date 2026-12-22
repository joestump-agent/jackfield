//
//  ChatView+Menu.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 11/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import TipKit

// MARK: - Menu Action

extension ChatView {
    enum MenuAction: Identifiable {
        case export
        case favourites
        case mediaFiles
        case modelParameters
        case systemPrompt
        case newChat
        case regenerateStarters

        var id: String { title }

        var title: String {
            switch self {
            case .export:              return String(localized: "Export")
            case .favourites:          return String(localized: "Favourites")
            case .mediaFiles:          return String(localized: "Media & Files")
            case .modelParameters:     return String(localized: "Model Parameters")
            case .systemPrompt:        return String(localized: "System Prompt")
            case .newChat:             return String(localized: "New Chat")
            case .regenerateStarters:  return String(localized: "Regenerate Starters")
            }
        }

        var systemImage: String {
            switch self {
            case .export:              return "square.and.arrow.up"
            case .favourites:          return "star"
            case .mediaFiles:          return "photo.on.rectangle"
            case .modelParameters:     return "slider.horizontal.3"
            case .systemPrompt:        return "text.bubble"
            case .newChat:             return "square.and.pencil"
            case .regenerateStarters:  return "arrow.clockwise"
            }
        }
    }
}

// MARK: - Toolbar

extension ChatView {
    /// The chat's toolbar: the target picker in the title area, the private toggle of an empty
    /// model chat, and the options menu.
    @ToolbarContentBuilder
    func chatToolbar<S: ChatSession>(_ session: S) -> some ToolbarContent {
        if let onOpenDrawer {
            ToolbarItem(placement: .navigation) {
                Button(action: onOpenDrawer) {
                    Image(systemName: "sidebar.leading")
                }
                .accessibilityLabel("Show Chats")
            }
        }
        ToolbarItem(placement: .principal) {
            targetPicker()
        }
        ToolbarItem(placement: .primaryAction) {
            if session.capabilities.supportsPrivateChat, session.canTogglePrivateChat {
                privateChatToggle
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                let actions = session.optionsMenuActions()
                menuContent(session, actions: actions, exportedData: session.menuExportedData)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel(String(localized: "More Options"))
            .popoverTip(session.showsOptionsMenuTip ? AppTips.chatOptions : nil)
        }
    }

    /// The private toggle of an empty model chat. It locks once the first message is sent, when
    /// the chat is no longer empty and its first message has decided whether it is saved.
    var privateChatToggle: some View {
        Button {
            session.togglePrivateChat()
        } label: {
            Image(systemName: session.isPrivateChat ? "lock.fill" : "lock")
        }
        .accessibilityLabel(String(localized: "Private Chat"))
        .accessibilityValue(session.isPrivateChat ? String(localized: "On") : String(localized: "Off"))
        .help(String(
            localized: "Private chats are not saved or synced, and they do not read or change personal memory."
        ))
        .popoverTip(AppTips.privateChat)
    }
}

// MARK: - Menu Builder

extension ChatView {
    @ViewBuilder
    var modelParametersSheet: some View {
        if let modelViewModel = session.modelViewModel, case .loaded(let loadedState) = modelViewModel.state {
            ChatModelParametersView(
                configuration: loadedState.modelConfiguration,
                estimatedCost: modelViewModel.estimatedConversationCost,
                onSave: { modelViewModel.send(.modelConfigurationChanged($0)) },
                isPresented: $showModelParametersSheet
            )
        }
    }

    @ViewBuilder
    func menuContent<S: ChatSession>(
        _ session: S,
        actions: [ChatView.MenuAction],
        exportedData: Data?
    ) -> some View {
        ForEach(actions) { action in
            menuActionRow(action, session: session, exportedData: exportedData)
        }
    }

    @ViewBuilder
    private func menuActionRow<S: ChatSession>(
        _ action: ChatView.MenuAction,
        session: S,
        exportedData: Data?
    ) -> some View {
        switch action {
        case .export:
            exportMenuRow(action, session: session, exportedData: exportedData)
        case .favourites:
            Button {
                AppTips.chatOptions.invalidate(reason: .actionPerformed)
                showFavouritesSheet = true
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
        case .mediaFiles:
            Button {
                AppTips.chatOptions.invalidate(reason: .actionPerformed)
                showMediaGallery = true
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
        case .modelParameters:
            Button {
                AppTips.chatOptions.invalidate(reason: .actionPerformed)
                showModelParametersSheet = true
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
        case .systemPrompt:
            Button {
                AppTips.chatOptions.invalidate(reason: .actionPerformed)
                showSystemPromptSheet = true
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
        case .newChat:
            Button {
                session.startNewChatInPlace()
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
        case .regenerateStarters:
            Button {
                session.regenerateStarters()
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
        }
    }

    @ViewBuilder
    private func exportMenuRow<S: ChatSession>(
        _ action: ChatView.MenuAction,
        session: S,
        exportedData: Data?
    ) -> some View {
        if let exportedData, let exportedText = String(data: exportedData, encoding: .utf8) {
            ShareLink(item: exportedText) {
                Label(action.title, systemImage: action.systemImage)
            }
        } else {
            Button {
                AppTips.chatOptions.invalidate(reason: .actionPerformed)
                session.modelViewModel?.send(.exportConversation)
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
        }
    }
}

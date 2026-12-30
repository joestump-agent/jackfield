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
        case info
        case export
        case favourites
        case mediaFiles
        case modelParameters
        case systemPrompt
        case newChat
        case regenerateCustomization

        var id: String { title }

        var title: String {
            switch self {
            case .info:                return String(localized: "Info")
            case .export:              return String(localized: "Export")
            case .favourites:          return String(localized: "Favourites")
            case .mediaFiles:          return String(localized: "Media & Files")
            case .modelParameters:     return String(localized: "Model Parameters")
            case .systemPrompt:        return String(localized: "System Prompt")
            case .newChat:             return String(localized: "New Chat")
            case .regenerateCustomization: return String(localized: "Regenerate Customization")
            }
        }

        var systemImage: String {
            switch self {
            case .info:                return "info.circle"
            case .export:              return "square.and.arrow.up"
            case .favourites:          return "star"
            case .mediaFiles:          return "photo.on.rectangle"
            case .modelParameters:     return "slider.horizontal.3"
            case .systemPrompt:        return "text.bubble"
            case .newChat:             return "square.and.pencil"
            case .regenerateCustomization: return "arrow.clockwise"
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
            menuItemView(session, action: action, exportedData: exportedData)
        }
    }

    @ViewBuilder
    private func menuItemView<S: ChatSession>(
        _ session: S,
        action: ChatView.MenuAction,
        exportedData: Data?
    ) -> some View {
        switch action {
        case .export:
            exportMenuItem(session, action: action, exportedData: exportedData)
        case .info, .favourites, .mediaFiles, .modelParameters, .systemPrompt, .newChat, .regenerateCustomization:
            standardMenuItem(session, action: action)
        }
    }

    @ViewBuilder
    private func exportMenuItem<S: ChatSession>(
        _ session: S,
        action: ChatView.MenuAction,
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

    @ViewBuilder
    private func standardMenuItem<S: ChatSession>(
        _ session: S,
        action: ChatView.MenuAction
    ) -> some View {
        let isRegeneratingCustomization: Bool
        switch action {
        case .regenerateCustomization:
            isRegeneratingCustomization = session.isRegeneratingCustomization
        default:
            isRegeneratingCustomization = false
        }
        return Button {
            handleMenuAction(session, action: action)
        } label: {
            HStack {
                Label(action.title, systemImage: action.systemImage)
                if isRegeneratingCustomization { ProgressView() }
            }
        }
        .disabled(isRegeneratingCustomization)
    }

    private func handleMenuAction<S: ChatSession>(_ session: S, action: ChatView.MenuAction) {
        switch action {
        case .info:
            AppTips.chatOptions.invalidate(reason: .actionPerformed)
            showSessionInfoSheet = true
        case .favourites:
            AppTips.chatOptions.invalidate(reason: .actionPerformed)
            showFavouritesSheet = true
        case .mediaFiles:
            AppTips.chatOptions.invalidate(reason: .actionPerformed)
            showMediaGallery = true
        case .modelParameters:
            AppTips.chatOptions.invalidate(reason: .actionPerformed)
            showModelParametersSheet = true
        case .systemPrompt:
            AppTips.chatOptions.invalidate(reason: .actionPerformed)
            showSystemPromptSheet = true
        case .newChat:
            session.startNewChatInPlace()
        case .regenerateCustomization:
            AppTips.chatOptions.invalidate(reason: .actionPerformed)
            session.regenerateCustomization()
        case .export:
            break
        }
    }
}

//
//  ConversationListView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import TipKit
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

struct ConversationListView: View {
    // MARK: - Properties

    @Environment(\.scenePhase) private var scenePhase
    @State private var hasBeenActive = false
    @State private var didEnterBackground = false

    let viewModel: ConversationListViewModel
    @Binding var isShowingBackupImporter: Bool
    @State var editingTagsConversation: Conversation?
    @State var conversationToDelete: Conversation?
    @State var renamingConversation: Conversation?
    @State var renameText: String = ""
    @State var isNamingFolder = false
    @State var folderNameDraft = ""
    @State var idsForNewFolder: [UUID] = []
    @State var isShowingBackupExporter = false
    @State var backupFileDocument: ConversationBackupFileDocument?
    let settingsManager: SettingsManagerProtocol = SettingsManager()
    let appReviewManager: AppReviewManagerProtocol = AppReviewManager()

    var activeConversationId: UUID?
    let onPrivateChatSelected: () -> Void
    var onRegenerateCustomization: ((Conversation) -> Void)?

    /// What the owner of the open agent chats says about a session, which recents rows use for
    /// their running marks. The server's answer is used when no open chat holds the session.
    var kagentActivity: ((String, String) -> KagentActiveSession?)?
    var a2aAgentName: ((String) -> String?)? = { agentID in
        A2AAgentStore.shared.listAgents().record(named: agentID)?.name
    }
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    // MARK: - View

    /// The list, wrapped in what its rows' swipe actions and context menus and the More menu end
    /// in: the rename, delete, tag, import and backup alerts, sheets and panels. They hang off the
    /// list itself, so they present wherever the drawer shows it.
    var body: some View {
        conversationAlerts(backupAlerts(backupDocuments(tagsSheet(list))))
    }

    private var list: some View {
        Group {
            switch viewModel.state {
            case .loading:
                ProgressView()
                    .accessibilityLabel(String(localized: "Loading conversations..."))
                    .tint(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded(let loadedState):
                loadedView(loadedState)
            }
        }
        .task {
            viewModel.send(.viewAppeared)
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Reload when the app comes back to the foreground so iCloud-synced
            // conversations from other devices are picked up automatically.
            if newPhase == .active, hasBeenActive, didEnterBackground {
                didEnterBackground = false
                viewModel.refresh()
            } else if newPhase == .active {
                hasBeenActive = true
                didEnterBackground = false
            } else if hasBeenActive, newPhase == .inactive || newPhase == .background {
                didEnterBackground = true
            }
        }
    }
}

// MARK: - Private

private extension ConversationListView {

    func scopedHistory(_ loadedState: ConversationListViewModel.LoadedState) -> some View {
        VStack(spacing: 0) {
            folderControls(loadedState)
            if loadedState.filteredConversations.isEmpty {
                filteredEmptyState(loadedState)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                conversationList(loadedState)
            }
        }
    }

    func loadedView(_ loadedState: ConversationListViewModel.LoadedState) -> some View {
        scopedHistory(loadedState)
            .onChange(of: loadedState.conversations.count, initial: true) { _, count in
                updateMemoryTipEligibility(conversationCount: count)
            }
    }

    /// Pinned, then one Recents header over the groups by day. A search or a tag filter narrows
    /// the same list, and reads its header as Results.
    func conversationList(_ loadedState: ConversationListViewModel.LoadedState) -> some View {
        let isFiltering = !loadedState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || loadedState.activeTagFilter != nil
        let sections = loadedState.groupedConversations
        let hasRecents = sections.contains { $0.period != .pinned }
        return List {
            // One header over the day groups, not one before each of them.
            if hasRecents {
                Section {
                    EmptyView()
                } header: {
                    ConversationSectionHeader(isFiltering ? "Results" : "Recents")
                }
                .listRowBackground(Color.clear)
            }
            ForEach(sections) { section in
                Section {
                    ForEach(Array(section.conversations.enumerated()), id: \.element.id) { index, conversation in
                        conversationRow(conversation, loadedState: loadedState)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                            .listRowSeparator(index == section.conversations.count - 1 ? .hidden : .automatic)
                            .contextMenu {
                                moveMenu(ids: [conversation.id], loaded: loadedState)
                                conversationContextMenu(conversation)
                            }
                            .popoverTip(organizationTip(for: conversation, loadedState: loadedState))
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    conversationToDelete = conversation
                                } label: {
                                    Label(String(localized: "Delete"), systemImage: "trash")
                                }
                                .tint(.red)
                            }
                    }
                } header: {
                    ConversationSectionHeader(period: section.period)
                }
            }
        }
        .listStyle(.plain)
        .frame(maxWidth: .infinity)
        #if os(iOS)
        .refreshable {
            await viewModel.refreshAsync()
        }
        #endif
    }

    @ViewBuilder
    func updateMetadataMenuAction(_ conversation: Conversation) -> some View {
        let isUpdatingMetadata = viewModel.metadataUpdateConversationID == conversation.id
        Button {
            AppTips.conversationOrganization.invalidate(reason: .actionPerformed)
            viewModel.send(.updateMetadata(conversation.id))
        } label: {
            HStack {
                Label(
                    isUpdatingMetadata ? String(localized: "Working...") : String(localized: "Update Metadata"),
                    systemImage: "sparkles"
                )
                if isUpdatingMetadata { ProgressView() }
            }
        }
        .disabled(isUpdatingMetadata)
    }

    @ViewBuilder
    func conversationContextMenu(_ conversation: Conversation) -> some View {
        let regenerateAction = ChatView.MenuAction.regenerateCustomization
        Button {
            AppTips.conversationOrganization.invalidate(reason: .actionPerformed)
            viewModel.send(.pinToggled(conversation.id))
        } label: {
            Label(
                conversation.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                systemImage: conversation.isPinned ? "pin.slash" : "pin"
            )
        }

        Button {
            AppTips.conversationOrganization.invalidate(reason: .actionPerformed)
            renameText = conversationTitle(conversation)
            renamingConversation = conversation
        } label: {
            Label(String(localized: "Rename"), systemImage: "pencil")
        }

        Button {
            AppTips.conversationOrganization.invalidate(reason: .actionPerformed)
            editingTagsConversation = conversation
        } label: {
            Label(String(localized: "Edit Tags"), systemImage: "tag")
        }

        updateMetadataMenuAction(conversation)

        Button {
            AppTips.conversationOrganization.invalidate(reason: .actionPerformed)
            regenerateCustomization(conversation)
        } label: {
            Label(regenerateAction.title, systemImage: regenerateAction.systemImage)
        }

        if let url = exportURL(for: conversation) {
            ShareLink(item: url) {
                Label(String(localized: "Export"), systemImage: "square.and.arrow.up")
            }
        }

        Divider()

        Button(role: .destructive) {
            AppTips.conversationOrganization.invalidate(reason: .actionPerformed)
            conversationToDelete = conversation
        } label: {
            Label(String(localized: "Delete"), systemImage: "trash")
        }
    }
}

#Preview("Empty project") {
    let folder = ConversationFolder(id: UUID(), name: "Reading", updatedAt: .now)
    let loaded = ConversationListViewModel.LoadedState(
        projectScope: ConversationProjectScope(projectIDs: [folder.id]), folders: [folder], hasLoadedFolders: true
    )
    ConversationListView(
        viewModel: ConversationListViewModel(state: .loaded(loaded)), isShowingBackupImporter: .constant(false),
        onPrivateChatSelected: {}
    )
        .frame(width: 320)
}

#Preview("Project with a pinned chat") {
    let folder = ConversationFolder(id: UUID(), name: "Projects", updatedAt: .now)
    let chat = Conversation(title: "Review", modelId: "Preview", isPinned: true,
                            tags: [.init(name: "UX", color: .blue)])
    let recent = Conversation(title: "Plan", modelId: "Preview", updatedAt: .now)
    let loaded = ConversationListViewModel.LoadedState(
        conversations: [chat, recent], filteredConversations: [chat, recent], folders: [folder],
        folderIDs: [chat.id: folder.id], hasLoadedFolders: true
    )
    ConversationListView(
        viewModel: ConversationListViewModel(state: .loaded(loaded)), isShowingBackupImporter: .constant(false),
        onPrivateChatSelected: {}
    )
        .frame(width: 600)
}

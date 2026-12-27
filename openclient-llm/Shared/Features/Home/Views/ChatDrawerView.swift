//
//  ChatDrawerView.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// Everything but the chat: Pinned, the project toggles that narrow Recents, Recents itself, and
/// the bottom bar with Settings, search and New Chat. On iPhone it slides over the chat from a
/// panel; on iPad at regular width and on Mac it is the sidebar.
struct ChatDrawerView: View {
    // MARK: - Properties

    let history: ConversationListViewModel
    /// Whether the drawer shows over the chat, which gives it a way to be closed.
    let isCompact: Bool
    /// The history's own `onNewConversation`, `onConversationSelected` and `onPrivateChatSelected`
    /// are wired by `HomeView`, which owns the history: New Chat, a row and the private chat all go
    /// through them, wherever in the drawer they are tapped.
    let onPrivateChatSelected: () -> Void
    var onRegenerateCustomization: ((Conversation) -> Void)?
    let onOpenSettings: () -> Void
    let onClose: () -> Void
    let kagentActivity: ((String, String) -> KagentActiveSession?)?
    var activeConversationId: UUID?
    @Binding var searchText: String
    /// Changes each time the search field is asked to take the focus, as the search shortcut asks.
    var searchFocusRequest = 0

    @State private var projectAction: ConversationProjectAction?
    @State private var isShowingBackupImporter = false
    @FocusState private var isSearchFocused: Bool
    @State private var dropTarget: UUID?
    #if os(macOS)
    /// Marks the Unfiled drop target, which has no project id of its own.
    private let unfiledDropID = UUID()
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // MARK: - View

    /// How far the compact drawer comes out: most of the width, so the list gets the room the
    /// chat gives up, and 360 points where the screen has them. A strip of the chat stays showing
    /// to tap to close the drawer.
    static func compactWidth(_ preferred: CGFloat, in available: CGFloat) -> CGFloat {
        max(0, min(max(preferred, available * 0.86), available - 28))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            projectToggles
            ConversationListView(
                viewModel: history,
                isShowingBackupImporter: $isShowingBackupImporter,
                activeConversationId: activeConversationId,
                onPrivateChatSelected: onPrivateChatSelected,
                onRegenerateCustomization: onRegenerateCustomization,
                onTagSearch: searchTag,
                kagentActivity: kagentActivity
            )
            bottomBar
        }
        .frame(maxHeight: .infinity)
        .background(.background)
        .conversationProjectDialogs(history: history, action: $projectAction)
    }

    // MARK: - Private

    private var loaded: ConversationListViewModel.LoadedState? {
        history.loadedState
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Chats")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let loaded {
                ConversationListOverflowMenu(
                    viewModel: history, loaded: loaded, isImporting: $isShowingBackupImporter
                )
            }
            if isCompact {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Close")
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.top, 4)
        .padding(.leading, 16)
        .padding(.trailing, 8)
    }

    /// The projects as toggles, several on at once, plus Unfiled as a drop target on Mac.
    private var projectToggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Text("Projects")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    projectAction = .create
                } label: {
                    Image(systemName: "plus")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New Project")
                .help("New Project")
                .disabled(!canEditProjects)
            }
            if loaded?.hasLoadedFolders != true, history.folderIssue == nil {
                ProgressView("Loading projects...")
            } else if loaded?.folders.isEmpty != false {
                Text("No Projects")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            FlowLayout(spacing: 8) {
                ForEach(loaded?.folders ?? []) { folder in
                    projectChip(folder)
                }
                #if os(macOS)
                if loaded?.folders.isEmpty == false {
                    unfiledDropTarget
                }
                #endif
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// New Chat from the bar: the history makes the chat and hands it to `HomeView`, which opens
    /// it as the root and closes the drawer.
    private func startNewChat() {
        history.send(.newConversationTapped)
    }

    private var canEditProjects: Bool {
        loaded?.hasLoadedFolders == true && !history.isSavingFolderChange
    }

    /// A tapped tag takes the search over: the field shows the tag and the list narrows to the
    /// chats that carry it, in place of whatever the search held.
    private func searchTag(_ tag: ConversationTag) {
        searchText = ConversationSearchQuery.forTag(named: tag.name)
    }

    private func projectChip(_ folder: ConversationFolder) -> some View {
        let isOn = history.requestedScope.projectIDs.contains(folder.id)
        let isTargeted = dropTarget == folder.id
        let isDropTargeted = Binding(
            get: { dropTarget == folder.id }, set: { dropTarget = $0 ? folder.id : nil }
        )
        return Button {
            history.toggleProject(folder.id)
        } label: {
            Label {
                Text(verbatim: folder.name).lineLimit(1)
            } icon: {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            }
            .font(.subheadline)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                isOn || isTargeted ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10),
                in: .capsule
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint("Filters Recents to this project.")
        .contextMenu {
            Button("Rename Project", systemImage: "pencil") { projectAction = .rename(folder) }
                .disabled(!canEditProjects)
            Button("Delete Project", systemImage: "trash", role: .destructive) { projectAction = .delete(folder) }
                .disabled(!canEditProjects)
        }
        #if os(macOS)
        .modifier(ProjectDropModifier(history: history, projectID: folder.id, isTargeted: isDropTargeted))
        #endif
    }

    #if os(macOS)
    private var unfiledDropTarget: some View {
        let isUnfiledTargeted = Binding(
            get: { dropTarget == unfiledDropID }, set: { dropTarget = $0 ? unfiledDropID : nil }
        )
        let isTargeted = dropTarget == unfiledDropID
        return Label {
            Text("Unfiled").lineLimit(1)
        } icon: {
            Image(systemName: "tray")
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isTargeted ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10), in: .capsule)
        .contentShape(Capsule())
        .help("Drop chats here to unfile them.")
        .accessibilityLabel("Unfiled")
        .accessibilityHint("Drop chats here to unfile them.")
        .modifier(UnfiledDropModifier(history: history, isTargeted: isUnfiledTargeted))
    }
    #endif

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .help("Settings")

            searchField

            // The drawer's one primary action: an accent glass circle, so it stands out from the gear.
            Button(action: startNewChat) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.tint(Color.appAccent), in: .circle)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Chat")
            .help("New Chat")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// The search field narrows the list in place by title and message text, by tag through a
    /// `#tag` term, and carries the tag filter while a search is on.
    private var searchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "Search"), text: $searchText)
                .focused($isSearchFocused)
                .accessibilityIdentifier("chatDrawerSearch")
                .onSubmit { isSearchFocused = false }
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .textFieldStyle(.plain)
                .submitLabel(.search)
            tagFilterMenu
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear Search"))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
        .background(.quaternary, in: .capsule)
        .onChange(of: searchText) { _, text in
            history.send(.searchChanged(text))
        }
        .task(id: searchFocusRequest) {
            // The field takes the focus once it is in the hierarchy, outside the update that asked.
            guard searchFocusRequest > 0 else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            isSearchFocused = true
        }
    }

    /// The tag filter, offered while a search is on: the field is focused or holds a query, or a
    /// tag is already filtering.
    @ViewBuilder
    private var tagFilterMenu: some View {
        if let loaded, isSearchOn, !loaded.scopedTags.isEmpty {
            Menu {
                Button {
                    history.send(.tagFilterChanged(nil))
                } label: {
                    Label("All Tags", systemImage: "tag")
                }
                Divider()
                ForEach(loaded.scopedTags, id: \.name) { tag in
                    Button {
                        history.send(.tagFilterChanged(loaded.activeTagFilter == tag.name ? nil : tag.name))
                    } label: {
                        Label {
                            Text(verbatim: tag.name)
                        } icon: {
                            Image(systemName: "tag.fill")
                                .foregroundStyle(tag.color.displayColor)
                        }
                    }
                }
            } label: {
                Image(systemName: loaded.activeTagFilter == nil
                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .frame(minWidth: 32, minHeight: 44)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Filter by Tag")
            .accessibilityValue(loaded.activeTagFilter ?? String(localized: "All Tags"))
            .help("Filter by Tag")
        }
    }

    private var isSearchOn: Bool {
        isSearchFocused || !searchText.isEmpty || history.loadedState?.activeTagFilter != nil
    }
}

#Preview("Compact drawer") {
    let folder = ConversationFolder(id: UUID(), name: "Design", updatedAt: .now)
    let pinned = Conversation(title: "Pinned review", modelId: "Preview", isPinned: true)
    let recent = Conversation(title: "Launch plan", modelId: "kagent/team/planner", updatedAt: .now)
    let loaded = ConversationListViewModel.LoadedState(
        conversations: [pinned, recent], filteredConversations: [pinned, recent], folders: [folder],
        hasLoadedFolders: true
    )
    ChatDrawerView(
        history: ConversationListViewModel(state: .loaded(loaded)), isCompact: true,
        onPrivateChatSelected: {},
        onOpenSettings: {}, onClose: {}, kagentActivity: nil, searchText: .constant("")
    )
    .frame(width: 320, height: 640)
}

#Preview("Sidebar drawer") {
    let folder = ConversationFolder(id: UUID(), name: "Design", updatedAt: .now)
    let recent = Conversation(title: "Launch plan", modelId: "Preview", updatedAt: .now)
    let loaded = ConversationListViewModel.LoadedState(
        conversations: [recent], filteredConversations: [recent], folders: [folder], hasLoadedFolders: true
    )
    ChatDrawerView(
        history: ConversationListViewModel(state: .loaded(loaded)), isCompact: false,
        onPrivateChatSelected: {},
        onOpenSettings: {}, onClose: {}, kagentActivity: nil, searchText: .constant("")
    )
    .frame(width: 300, height: 480)
}

#if os(macOS)
private struct ProjectDropModifier: ViewModifier {
    let history: ConversationListViewModel
    let projectID: UUID
    @Binding var isTargeted: Bool

    func body(content: Content) -> some View {
        content.dropDestination(for: ChatFolderDrag.self) { items, _ in
            history.moveChats(items, to: projectID)
        } isTargeted: { isTargeted = $0 }
    }
}

private struct UnfiledDropModifier: ViewModifier {
    let history: ConversationListViewModel
    @Binding var isTargeted: Bool

    func body(content: Content) -> some View {
        content.dropDestination(for: ChatFolderDrag.self) { items, _ in
            history.moveChats(items, to: nil)
        } isTargeted: { isTargeted = $0 }
    }
}
#endif

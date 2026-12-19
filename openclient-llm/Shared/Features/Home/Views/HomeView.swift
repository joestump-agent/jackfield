//
//  HomeView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

struct HomeView: View {
    // MARK: - Properties

    @Binding private var pendingSpotlightConversationID: UUID?

    @State private var viewModel = HomeViewModel()
    /// Read for the Agents tab, which is offered only for a signed-in kagent session.
    @State private var kagentAuthManager = KagentAuthManager.shared
    /// The Agents tab's state, kept here so its open chats outlive the tab's views.
    @State private var kagentAgentsTab = KagentAgentsTabViewModel()
    @Environment(\.scenePhase) private var scenePhase
    /// The Settings page to open when Settings is next shown, set by the Agents tab's shortcut.
    @State private var requestedSettingsDestination: SettingsDestination?
    @State var selectedConversation: Conversation?
    @State private var newChatPlacement: (conversationID: UUID, folderID: UUID)?
    @State var isPrivateChatActive: Bool = false
    /// The agent a new chat opens with, when the last target used was an agent. It is read when
    /// New Chat is tapped and cleared when a chat is opened from the history.
    @State private var newChatAgent: KagentAgentSummary?

#if os(macOS)
    @State private var macHistory = ConversationListViewModel()
    @State private var sidebarDestination: MacChatSidebar.Destination = .history(.all)
    @State private var macSearchRequested = false
    private var folderScope: ConversationFolderScope {
        if case .history(let scope) = sidebarDestination { return scope }
        return .all
    }
#endif

#if os(iOS)
    @State var mobileHistory = ConversationListViewModel()
    @State var showsFolderDrawer = false
    private var folderScope: ConversationFolderScope { mobileHistory.requestedScope }
    @State var selectedTab: AppTab = .chats
    @State var searchText = ""
    /// Search is showing in place of the Chats history.
    @State var isSearchActive = false
    @State var isSidebarSearchVisible = false
    @State var isSidebarSearchFocusRequested = false
    @State var isSidebarSearchFocused = false
#endif

    // MARK: - Init

    init(pendingSpotlightConversationID: Binding<UUID?> = .constant(nil)) {
        _pendingSpotlightConversationID = pendingSpotlightConversationID
    }

    // MARK: - View

    /// Opens Settings on its Agents page, where the kagent server is set up.
    func openSettingsAgentsPage() {
        requestedSettingsDestination = .agents
#if os(macOS)
        selectMacDestination(.settings)
#else
        selectedTab = .settings
#endif
    }

    var body: some View {
        Group {
#if os(macOS)
            macOSLayout
#else
            iOSLayout
                .modifier(MobileFolderDrawerPresentation(
                    history: mobileHistory,
                    isPresented: $showsFolderDrawer,
                    onSelect: selectMobileFolder
                ))
#endif
        }
        .onChange(of: pendingSpotlightConversationID, initial: true) {
            guard let id = pendingSpotlightConversationID else { return }
            pendingSpotlightConversationID = nil
            viewModel.send(.spotlightConversationRequested(id))
        }
        .task {
            viewModel.send(.viewAppeared)
        }
        // The Agents tab's chats stay open while other pages show, so they hear from here when
        // the app comes and goes and when the kagent session ends.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: kagentAgentsTab.send(.sceneBecameActive)
            case .background: kagentAgentsTab.send(.sceneEnteredBackground)
            default: break
            }
        }
        .onChange(of: kagentAuthManager.isSignedIn) {
            kagentAgentsTab.send(.sessionChanged)
        }
        .onChange(of: viewModel.isPrivateChatRequested, initial: true) {
            guard viewModel.isPrivateChatRequested else { return }
#if os(iOS)
            showsFolderDrawer = false
            dismissSearch()
            openConversation(nil)
            selectedTab = .chats
#elseif os(macOS)
            openConversation(nil)
            showMacHistoryForExternalEntry()
#endif
            isPrivateChatActive = true
            viewModel.send(.privateChatRequestConsumed)
        }
        .onChange(of: viewModel.pendingConversation, initial: true) {
            guard let conversation = viewModel.pendingConversation else { return }
#if os(iOS)
            showsFolderDrawer = false
            dismissSearch()
            isPrivateChatActive = false
            selectedTab = .chats
#elseif os(macOS)
            isPrivateChatActive = false
            showMacHistoryForExternalEntry()
#endif
            openConversation(conversation)
            viewModel.send(.pendingConversationConsumed)
        }
        .onChange(of: viewModel.pendingShortcutAction, initial: true) {
            guard let action = viewModel.pendingShortcutAction else { return }
            handleShortcutAction(action)
            viewModel.send(.shortcutActionConsumed)
        }
#if os(iOS)
        .onChange(of: viewModel.hasPendingShare, initial: true) {
            guard viewModel.hasPendingShare else { return }
            viewModel.send(.shareItemReceived)
        }
#endif
        .onChange(of: viewModel.pendingURLSchemeAction, initial: true) {
            guard viewModel.pendingURLSchemeAction != nil else { return }
            viewModel.send(.urlSchemeActionReceived)
        }
    }
}

// MARK: - Private

private extension HomeView {
#if os(iOS)
    var iOSLayout: some View {
        iOSTabs
            .tabViewStyle(.sidebarAdaptable)
            .tabViewSidebarHeader {
                if UIDevice.current.userInterfaceIdiom == .pad { iPadSidebarSearch }
            }
            .tabViewSidebarFooter {
                if UIDevice.current.userInterfaceIdiom == .pad { iPadFolderSidebar }
            }
            .task { mobileHistory.send(.viewAppeared) }
            .onDisappear {
                mobileHistory.onConversationSelected = nil
                mobileHistory.onNewConversation = nil
                mobileHistory.onPrivateChatSelected = nil
            }
            .onChange(of: kagentAuthManager.isSignedIn) { _, isSignedIn in
                // The tab leaves the bar on sign-out; its selection cannot stay on it.
                selectedTab = KagentAgentsTabVisibility.selection(
                    selected: selectedTab, agents: .agents, fallback: .chats, isSignedIn: isSignedIn
                )
            }
            .onChange(of: selectedTab) { _, tab in
                if tab != .chats {
                    showsFolderDrawer = false
                    dismissSearch()
                }
            }
            .onChange(of: selectedConversation) { _, conversation in
                if conversation != nil {
                    showsFolderDrawer = false
                    dismissSearch()
                }
            }
            .onChange(of: isPrivateChatActive) { _, active in
                if active {
                    showsFolderDrawer = false
                    dismissSearch()
                }
            }
    }

    var iOSTabs: some View {
        TabView(selection: tabSelection) {
            Tab(value: AppTab.chats) {
                chatsTab
                    .modifier(TabBarPlacementObserver(onChange: updateSidebarPlacement))
            } label: {
                Label {
                    Text(String(localized: "Chats"))
                } icon: {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .symbolEffect(.bounce, value: selectedTab)
                }
            }
            Tab(value: AppTab.settings) {
                SettingsView(requestedDestination: $requestedSettingsDestination)
                    .modifier(TabBarPlacementObserver(onChange: updateSidebarPlacement))
            } label: {
                Label {
                    Text(String(localized: "Settings"))
                } icon: {
                    Image(systemName: "gearshape")
                        .symbolEffect(.rotate, value: selectedTab)
                }
            }
            Tab(value: AppTab.agents) {
                KagentAgentsTabView(viewModel: kagentAgentsTab) { openSettingsAgentsPage() }
                    .modifier(TabBarPlacementObserver(onChange: updateSidebarPlacement))
            } label: {
                Label {
                    Text(KagentAgentsTabVisibility.title)
                } icon: {
                    Image(systemName: KagentAgentsTabVisibility.symbol)
                        .symbolEffect(.bounce, value: selectedTab)
                }
            }
            .hidden(!showsKagentAgentsTab)
        }
    }

    /// Chats shows its history with the Search screen over it. Search has no tab of its own: the
    /// iPad sidebar's field opens it when the sidebar is visible, and the history's toolbar button
    /// does otherwise, in which case the Search screen brings its own field. The history stays
    /// underneath, so an open chat and the list's position survive a search.
    var chatsTab: some View {
        ZStack {
            iPhoneChatsLayout
                .accessibilityHidden(isSearchActive)
            if isSearchActive {
                searchScreen
            }
        }
    }

    var searchScreen: some View {
        SearchConversationsView(
            searchText: $searchText,
            showsSearchField: !isSidebarSearchVisible,
            sidebarFolderHistory: isSidebarSearchVisible ? mobileHistory : nil,
            onConversationSelected: openSearchResult,
            onDismiss: dismissSearch
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(
            // A tap on the results takes the focus from the sidebar's field. Without the sidebar
            // there is none to take, and the gesture would swallow the taps on the results.
            TapGesture().onEnded {
                isSidebarSearchFocusRequested = false
                isSidebarSearchFocused = false
            },
            isEnabled: isSidebarSearchVisible
        )
        .task(id: isSidebarSearchFocusRequested) {
            // Without the sidebar no field takes the request, so it ends once the screen is up.
            guard isSidebarSearchFocusRequested, !isSidebarSearchVisible else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            isSidebarSearchFocusRequested = false
        }
    }

    var iPhoneChatsLayout: some View {
        NavigationStack {
            ConversationListView(
                viewModel: mobileHistory,
                folderScope: Binding(get: { folderScope }, set: { mobileHistory.setFolderScope($0) }),
                activeConversationId: selectedConversation?.id,
                onShowFolders: canOpenFolderDrawer ? { showsFolderDrawer = true } : nil,
                onNewConversation: openNewConversation,
                onConversationSelected: openConversation,
                onPrivateChatSelected: { isPrivateChatActive = true },
                kagentActivity: { agentID, sessionID in
                    kagentAgentsTab.activity(agentID: agentID, session: sessionID)
                }
            )
            .toolbar {
                // The iPad sidebar has its own search field; the history offers search without it.
                if !isSidebarSearchVisible {
                    ToolbarItem(placement: .primaryAction) {
                        Button(
                            String(localized: "Search conversations"),
                            systemImage: "magnifyingglass",
                            action: activateSearch
                        )
                    }
                }
            }
            .navigationDestination(item: $selectedConversation, destination: chatDestination)
            .navigationDestination(isPresented: $isPrivateChatActive) {
                ChatView(isPrivateChat: true)
            }
        }
    }

#endif

    /// Whether the Agents tab is offered; it needs a signed-in kagent session.
    var showsKagentAgentsTab: Bool {
        KagentAgentsTabVisibility.isShown(isSignedIn: kagentAuthManager.isSignedIn)
    }

    func handleShortcutAction(_ action: ShortcutAction) {
        switch action {
        case .newChat:
            viewModel.send(.newChatShortcutTriggered)
        case .newPrivateChat:
            viewModel.send(.newPrivateChatShortcutTriggered)
        case .search:
#if os(iOS)
            showsFolderDrawer = false
            activateSearch()
#else
            selectedConversation = nil
            isPrivateChatActive = false
            showMacHistoryForExternalEntry()
            macSearchRequested = true
#endif
        }
    }

#if os(macOS)
    var macOSLayout: some View {
        NavigationSplitView {
            MacChatSidebar(
                selection: Binding(
                    get: { sidebarDestination },
                    set: { destination in selectMacDestination(destination) }
                ),
                history: macHistory,
                showsFolderIssues: selectedConversation != nil || isPrivateChatActive || !isShowingMacHistory,
                showsAgents: showsKagentAgentsTab,
                agentsActivityCount: kagentAgentsTab.activeSessionCount
            )
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            macHistory.send(.viewAppeared)
            // The sidebar badges what is running while the Agents tab is not shown, so the tab
            // keeps that fresh for it.
            kagentAgentsTab.send(.sidebarWatching(true))
        }
        .onDisappear {
            kagentAgentsTab.send(.sidebarWatching(false))
        }
        .onChange(of: kagentAuthManager.isSignedIn) { _, isSignedIn in
            // The row leaves the sidebar on sign-out; its selection cannot stay on it.
            if KagentAgentsTabVisibility.selection(
                selected: sidebarDestination, agents: .agents, fallback: .history(.all), isSignedIn: isSignedIn
            ) != sidebarDestination {
                showMacHistoryForExternalEntry()
            }
        }
        .onChange(of: macHistory.requestedScope) { _, scope in
            if isShowingMacHistory, folderScope != scope {
                sidebarDestination = .history(scope)
            }
        }
    }

    var isShowingMacHistory: Bool {
        if case .history = sidebarDestination { return true }
        return false
    }

    func selectMacDestination(_ destination: MacChatSidebar.Destination) {
        openConversation(nil)
        isPrivateChatActive = false
        sidebarDestination = destination
        if case .history(let scope) = destination {
            macHistory.setFolderScope(scope)
        } else {
            macHistory.moveSelection = nil
        }
    }

    func showMacHistoryForExternalEntry() {
        if !isShowingMacHistory {
            sidebarDestination = .history(.all)
            macHistory.setFolderScope(.all)
        }
    }

    @ViewBuilder
    var detailContent: some View {
        switch sidebarDestination {
        case .history:
            NavigationStack {
                ConversationListView(
                    viewModel: macHistory,
                    folderScope: Binding(get: { folderScope }, set: { selectMacDestination(.history($0)) }),
                    activeConversationId: selectedConversation?.id,
                    macSearchRequest: $macSearchRequested,
                    onNewConversation: openNewConversation,
                    onConversationSelected: openConversation,
                    onPrivateChatSelected: {
                        openConversation(nil)
                        isPrivateChatActive = true
                    },
                    kagentActivity: { agentID, sessionID in
                        kagentAgentsTab.activity(agentID: agentID, session: sessionID)
                    }
                )
                .navigationDestination(item: $selectedConversation, destination: chatDestination)
                .navigationDestination(isPresented: $isPrivateChatActive) {
                    ChatView(isPrivateChat: true)
                }
            }
            .focusedSceneValue(\.conversationListViewModel, macHistory)
        case .settings:
            SettingsView(requestedDestination: $requestedSettingsDestination)
        case .agents:
            KagentAgentsTabView(viewModel: kagentAgentsTab) { openSettingsAgentsPage() }
        }
    }
#endif

    func openNewConversation(_ conversation: Conversation) {
#if os(macOS)
        isPrivateChatActive = false
#endif
        if case .folder(let id) = folderScope {
            newChatPlacement = (conversation.id, id)
        } else {
            newChatPlacement = nil
        }
        // A new chat opens with the last target used: an agent chat when the last one was with an
        // agent, and a model chat otherwise, which picks up the saved model of its own.
        if case .agent(let agent) = ChatLastTargetStore.shared.load() {
            newChatAgent = agent
        } else {
            newChatAgent = nil
        }
        selectedConversation = conversation
    }

    func chatDestination(_ conversation: Conversation) -> some View {
        Group {
            if let agent = newChatAgent ?? conversation.agentID.flatMap(Self.kagentAgent(for:)) {
                ChatView(
                    conversation: conversation,
                    initialFolderID: newChatPlacement?.conversationID == conversation.id
                        ? newChatPlacement?.folderID : nil,
                    shareItem: viewModel.pendingShareItem,
                    urlSchemeText: viewModel.pendingURLSchemeText,
                    agent: agent,
                    // The Agents tab keeps this chat as it keeps the ones it opens itself: one chat
                    // per session, under the stream cap.
                    kagentViewModel: kagentAgentsTab.chat(for: agent, conversation: conversation),
                    onForkCreated: { fork in
                        guard selectedConversation?.id == conversation.id, !isPrivateChatActive else { return }
#if os(iOS)
                        guard selectedTab == .chats, !isSearchActive else { return }
#endif
                        openConversation(fork)
                    },
                    onShareItemProcessed: { viewModel.send(.shareItemConsumed) },
                    onURLSchemeTextProcessed: { viewModel.send(.urlSchemeTextConsumed) }
                )
            } else {
                ChatView(
                    conversation: conversation,
                    initialFolderID: newChatPlacement?.conversationID == conversation.id
                        ? newChatPlacement?.folderID : nil,
                    shareItem: viewModel.pendingShareItem,
                    urlSchemeText: viewModel.pendingURLSchemeText,
                    onForkCreated: { fork in
                        guard selectedConversation?.id == conversation.id, !isPrivateChatActive else { return }
#if os(iOS)
                        guard selectedTab == .chats, !isSearchActive else { return }
#endif
                        openConversation(fork)
                    },
                    onShareItemProcessed: { viewModel.send(.shareItemConsumed) },
                    onURLSchemeTextProcessed: { viewModel.send(.urlSchemeTextConsumed) }
                )
            }
        }
        .id(conversation.id)
    }

    /// The agent a conversation's reserved `kagent:` model id names, for opening it as an agent
    /// chat. The id is the agent's `namespace/name`. An id that does not split into both still
    /// names an agent, as a whole: the chat opens with that agent rather than as a model chat,
    /// which would send to the chat server under the id and rewrite it with a real model.
    static func kagentAgent(for agentID: String) -> KagentAgentSummary? {
        guard !agentID.isEmpty else { return nil }
        guard let slash = agentID.firstIndex(of: "/"),
              !agentID[..<slash].isEmpty, !agentID[agentID.index(after: slash)...].isEmpty else {
            return KagentAgentSummary(id: agentID, namespace: agentID, name: agentID)
        }
        let namespace = String(agentID[..<slash])
        let name = String(agentID[agentID.index(after: slash)...])
        return KagentAgentSummary(id: agentID, namespace: namespace, name: name)
    }
}

extension HomeView {
    func openConversation(_ conversation: Conversation?) {
        newChatPlacement = nil
        newChatAgent = nil
        selectedConversation = conversation
    }
}

// MARK: - Hashable

extension Conversation: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

#Preview {
    HomeView()
}

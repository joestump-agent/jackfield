//
//  HomeView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The app's one root: a chat, with everything else in a drawer. On iPhone the drawer slides over
/// the chat from its leading edge; on iPad at regular width and on Mac it is the sidebar.
struct HomeView: View {
    // MARK: - Properties

    @Binding private var pendingSpotlightConversationID: UUID?

    @State private var viewModel = HomeViewModel()
    /// The history the drawer lists, and the one that makes a new chat.
    @State private var history = ConversationListViewModel()
    /// The agent chats that are open, which hear the scene, sign-out and connectivity events here.
    @State private var agentChats = A2AOpenChatsViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// Whether the drawer shows over the chat rather than beside it.
    private var isCompact: Bool { horizontalSizeClass == .compact }
    @State private var isDrawerOpen = false
    /// The compact drawer's width where the screen has it, before it is narrowed to the screen.
    @ScaledMetric(relativeTo: .body) private var drawerPreferredWidth: CGFloat = 360
    #else
    private let isCompact = false
    #endif
    /// The sidebar's visibility at regular width, which the chat's leading button toggles.
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    #if os(iOS)
    @State private var showsSettings = false
    #endif
    @State private var settingsDestinationRequest = SettingsDestinationRequest.shared
    @State var selectedConversation: Conversation?
    @State private var newChatPlacement: (conversationID: UUID, folderID: UUID)?
    @State var isPrivateChatActive: Bool = false
    /// The agent a new chat opens with, when the last target used was an agent. It is read when
    /// New Chat is tapped and cleared when a chat is opened from the history.
    @State private var newChatAgent: A2AAgentSummary?
    /// The drawer's search, kept here so it survives the drawer closing and layout changes.
    @State private var searchText = ""
    /// Changes each time the drawer's search field is asked to take the focus.
    @State private var searchFocusRequest = 0
    /// A drawer regeneration request waiting for the chosen chat's session to load.
    @State private var customizationRegenerationConversationID: UUID?

    // MARK: - Init

    init(pendingSpotlightConversationID: Binding<UUID?> = .constant(nil)) {
        _pendingSpotlightConversationID = pendingSpotlightConversationID
    }

    // MARK: - View

    var body: some View {
        rootLayout
            .onChange(of: pendingSpotlightConversationID, initial: true) {
                guard let id = pendingSpotlightConversationID else { return }
                pendingSpotlightConversationID = nil
                viewModel.send(.spotlightConversationRequested(id))
            }
            .task {
                viewModel.send(.viewAppeared)
                history.send(.viewAppeared)
                // The one place the history's callbacks are wired: New Chat, a chat chosen in the
                // drawer and the private chat all open the root from here, and New Chat closes the
                // drawer over it on iPhone.
                history.onNewConversation = { conversation in
                    openNewConversation(conversation)
                    closeDrawer()
                }
                history.onConversationSelected = { conversation in
                    guard let conversation else { return }
                    openDrawerConversation(conversation)
                }
                history.onPrivateChatSelected = startPrivateChat
                agentChats.send(.viewAppeared)
            }
            // The agent chats stay open while the user is elsewhere, so they hear from here when
            // the app comes and goes and when the A2A context ends.
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: agentChats.send(.sceneBecameActive)
                case .background: agentChats.send(.sceneEnteredBackground)
                default: break
                }
            }
            .task {
                let notifications = NotificationCenter.default.notifications(named: .a2aAgentDidDelete)
                for await notification in notifications {
                    guard let agentID = notification.object as? String else { continue }
                    agentChats.dropChats(forAgent: agentID)
                }
            }
            .onChange(of: rootNeedsChat, initial: true) {
                ensureRootChat()
            }
            .onChange(of: history.state) {
                ensureRootChat()
            }
            .onChange(of: viewModel.isPrivateChatRequested, initial: true) {
                guard viewModel.isPrivateChatRequested else { return }
                openConversation(nil)
                isPrivateChatActive = true
                closeDrawer()
                viewModel.send(.privateChatRequestConsumed)
            }
            .onChange(of: viewModel.pendingConversation, initial: true) {
                guard let conversation = viewModel.pendingConversation else { return }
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
            .sheet(isPresented: $showsSettings) {
                SettingsView(requestedDestination: $settingsDestinationRequest.requestedDestination)
            }
            #endif
            .onChange(of: viewModel.pendingURLSchemeAction, initial: true) {
                guard viewModel.pendingURLSchemeAction != nil else { return }
                viewModel.send(.urlSchemeActionReceived)
            }
    }

    // MARK: - Private

    /// Whether nothing is on screen that a chat fills: the app opens on a chat, so an empty one
    /// takes the root until the user opens another.
    private var rootNeedsChat: Bool {
        selectedConversation == nil && !isPrivateChatActive
    }

    private func ensureRootChat() {
        guard rootNeedsChat else { return }
        history.send(.newConversationTapped)
    }

    @ViewBuilder
    private var rootLayout: some View {
        #if os(iOS)
        if isCompact {
            compactLayout
        } else {
            splitLayout
        }
        #else
        splitLayout
        #endif
    }

    #if os(iOS)

    /// The chat, with the drawer over its leading edge when it is open.
    private var compactLayout: some View {
        GeometryReader { geometry in
            let drawerWidth = ChatDrawerView.compactWidth(drawerPreferredWidth, in: geometry.size.width)
            ZStack(alignment: .leading) {
                chatRoot
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .disabled(isDrawerOpen)
                    .accessibilityHidden(isDrawerOpen)
                    .simultaneousGesture(edgeSwipe)
                if isDrawerOpen {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .onTapGesture(perform: closeDrawer)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
                compactDrawer
                    .frame(width: drawerWidth)
                    .frame(maxHeight: .infinity)
                    .background(.background, ignoresSafeAreaEdges: [.vertical, .leading])
                    .offset(x: isDrawerOpen ? 0 : -drawerWidth)
                    .allowsHitTesting(isDrawerOpen)
                    .accessibilityHidden(!isDrawerOpen)
                    .accessibilityAddTraits(isDrawerOpen ? [.isModal] : [])
                    .accessibilityAction(.escape) { if isDrawerOpen { closeDrawer() } }
                    .zIndex(1)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isDrawerOpen)
        }
    }

    private var compactDrawer: some View {
        ChatDrawerView(
            history: history,
                isCompact: true,
            onPrivateChatSelected: startPrivateChat,
            onRegenerateCustomization: requestCustomizationRegeneration,
            onOpenSettings: { openSettings() },
            onClose: closeDrawer,
            a2aActivity: { agentID, sessionID in agentChats.activity(agentID: agentID, contextID: sessionID) },
            activeConversationId: selectedConversation?.id,
            searchText: $searchText,
            searchFocusRequest: searchFocusRequest
        )
    }

    /// A swipe from the leading edge opens the drawer, as the edge gesture a navigation stack has.
    private var edgeSwipe: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .local)
            .onEnded { value in
                guard !isDrawerOpen, value.startLocation.x < 40,
                      value.translation.width > 80,
                      abs(value.translation.height) < abs(value.translation.width) else { return }
                isDrawerOpen = true
            }
    }

    #endif

    /// The drawer as the sidebar, beside the chat.
    private var splitLayout: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            ChatDrawerView(
                history: history,
                isCompact: false,
                onPrivateChatSelected: startPrivateChat,
                onRegenerateCustomization: requestCustomizationRegeneration,
                onOpenSettings: { openSettings() },
                onClose: {},
                a2aActivity: { agentID, sessionID in agentChats.activity(agentID: agentID, contextID: sessionID) },
                activeConversationId: selectedConversation?.id,
                searchText: $searchText,
                searchFocusRequest: searchFocusRequest
            )
            .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 420)
        } detail: {
            chatRoot
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        #if os(macOS)
        .focusedSceneValue(\.conversationListViewModel, history)
        #endif
    }

    /// What fills the root: the private chat while one is on, and otherwise the open chat.
    @ViewBuilder
    private var chatRoot: some View {
        if isPrivateChatActive {
            chatView(for: nil)
                .id("private")
        } else if let conversation = selectedConversation {
            chatView(for: conversation)
                .id(conversation.id)
        }
    }

    /// What fills the root for one chat. An agent conversation is opened as the agent chat it
    /// names, through the owner of the open agent chats, so it is the same chat each time it is
    /// opened.
    @ViewBuilder
    private func chatView(for conversation: Conversation?) -> some View {
        let placement = conversation.flatMap { candidate in
            newChatPlacement?.conversationID == candidate.id ? newChatPlacement?.folderID : nil
        }
        let agent = conversation.flatMap { newChatAgent ?? agentTarget(for: $0) }
        if conversation?.isAgentChat == true, newChatAgent == nil, agent == nil {
            // A reserved id that names no agent cannot be opened: as a model chat it would
            // send the transcript to the chat server and have its id rewritten.
            ContentUnavailableView {
                Label("Agent Chat", systemImage: "sparkles")
            } description: {
                Text("This chat names no agent, so it can't be opened.")
            }
        } else {
            ChatView(
                conversation: conversation,
                initialFolderID: placement,
                isPrivateChat: conversation == nil,
                agent: agent,
                agentChat: conversation.flatMap { conversation in
                    agent.map { agentChats.chat(for: conversation, agent: $0) }
                },
                onForkCreated: { fork in
                    guard let conversation, selectedConversation?.id == conversation.id,
                          !isPrivateChatActive else { return }
                    openConversation(fork)
                },
                onShareItemProcessed: { viewModel.send(.shareItemConsumed) },
                onURLSchemeTextProcessed: { viewModel.send(.urlSchemeTextConsumed) },
                onOpenDrawer: openDrawerButton,
                onCustomizationSettingsTapped: { openSettings(destination: .modelsCustomization) },
                agentChatsOwner: agentChats,
                onTargetSwitched: openSwitchedChat,
                customizationRegenerationConversationID: customizationRegenerationConversationID,
                onCustomizationRegenerationConsumed: { customizationRegenerationConversationID = nil }
            )
        }
    }

    /// The chat's leading button opens the drawer. On Mac the window's own sidebar toggle does.
    private var openDrawerButton: (() -> Void)? {
        #if os(macOS)
        nil
        #else
        toggleDrawer
        #endif
    }

    func handleShortcutAction(_ action: ShortcutAction) {
        switch action {
        case .newChat:
            viewModel.send(.newChatShortcutTriggered)
        case .newPrivateChat:
            viewModel.send(.newPrivateChatShortcutTriggered)
        case .search:
            searchFocusRequest += 1
            #if os(iOS)
            if isCompact {
                isDrawerOpen = true
            } else {
                columnVisibility = .all
            }
            #else
            columnVisibility = .all
            #endif
        }
    }

    func toggleDrawer() {
        #if os(iOS)
        if isCompact {
            isDrawerOpen.toggle()
            return
        }
        #endif
        columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
    }

    func closeDrawer() {
        #if os(iOS)
        guard isDrawerOpen else { return }
        isDrawerOpen = false
        #endif
    }

    func openSettings(destination: SettingsDestination? = nil) {
        if let destination {
            settingsDestinationRequest.requestedDestination = destination
        }
        #if os(macOS)
        openWindow(id: SettingsWindow.id)
        #else
        showsSettings = true
        #endif
    }

}

// MARK: - Actions

extension HomeView {
    func agentTarget(for conversation: Conversation) -> A2AAgentSummary? {
        if let agentID = conversation.a2aAgentID,
           let record = A2AAgentStore.shared.listAgents().record(named: agentID) {
            return A2AAgentSummary(id: record.id, namespace: record.id, name: record.name)
        }
        return conversation.a2aChatTarget
    }

    func requestCustomizationRegeneration(for conversation: Conversation) {
        customizationRegenerationConversationID = conversation.id
        openDrawerConversation(conversation)
    }

    /// A chat chosen from the drawer, which closes the compact drawer over it.
    func openDrawerConversation(_ conversation: Conversation) {
        openConversation(conversation)
        closeDrawer()
    }

    func startPrivateChat() {
        openConversation(nil)
        isPrivateChatActive = true
        closeDrawer()
    }

    /// New Chat opens an empty chat with the last target used: an agent chat when the last one was
    /// with an agent, and a model chat otherwise, which picks up the saved model of its own. With
    /// exactly one project on, the chat is filed into it on first save.
    func openNewConversation(_ conversation: Conversation) {
        isPrivateChatActive = false
        if let projectID = history.soleProjectID {
            newChatPlacement = (conversation.id, projectID)
        } else {
            newChatPlacement = nil
        }
        if case .agent(let agent) = ChatLastTargetStore.shared.load() {
            newChatAgent = agent
        } else {
            newChatAgent = nil
        }
        selectedConversation = conversation
    }

    func openConversation(_ conversation: Conversation?) {
        newChatPlacement = nil
        newChatAgent = nil
        isPrivateChatActive = false
        selectedConversation = conversation
    }

    /// The target picker changed the kind of chat on screen. The root follows it, so the chat on
    /// screen is the one the drawer marks, New Chat leaves behind and reopening from the drawer
    /// finds; a model chat the picker started is opened on its own conversation, and an agent chat
    /// on the one its open chat already runs on, so the same chat stays on screen.
    func openSwitchedChat(_ opened: ChatTargetSwitchOpenedChat) {
        newChatAgent = opened.agent
        isPrivateChatActive = false
        selectedConversation = opened.conversation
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

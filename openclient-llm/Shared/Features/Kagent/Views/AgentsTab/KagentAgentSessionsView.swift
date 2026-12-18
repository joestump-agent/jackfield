//
//  KagentAgentSessionsView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// An agent's chats, laid out like the Chats history: day sections, newest first, and New Chat in
/// the toolbar. A row opens the chat the Agents tab keeps for its session; New Chat opens the
/// agent's unsaved chat, whose first message creates the session.
struct KagentAgentSessionsView: View {
    // MARK: - Types

    /// How the list opens a chat. The Agents tab's list opens the chats its view model keeps, so
    /// that leaving a chat for another one and coming back finds the same chat still streaming; a
    /// list on its own opens a chat of its own each time.
    struct ChatOpening {
        /// The chat of a session the row names.
        var session: (KagentSessionSummary) -> KagentChatViewModel
        /// The agent's New Chat, whose first message creates its session.
        var newChat: () -> KagentChatViewModel

        /// A chat of its own for each opening, which nothing outlives: what a list away from the
        /// Agents tab does, as a preview's list does.
        static func ownChats(for agent: KagentAgentSummary) -> ChatOpening {
            ChatOpening(
                session: { KagentChatViewModel(agent: agent, session: $0) },
                newChat: { KagentChatViewModel(agent: agent) }
            )
        }
    }

    // MARK: - Properties

    @State private var viewModel: KagentAgentSessionsViewModel
    @State private var openChat: KagentChatRoute?
    /// The chat a swipe on its row asked to delete, which is confirmed before anything is sent.
    @State private var sessionToDelete: KagentSessionSummary?

    private let chatOpening: ChatOpening

    /// Opens the app's Settings, which hold the kagent sign-in.
    private let onOpenSettings: (() -> Void)?

    // MARK: - Init

    init(agent: KagentAgentSummary, chatOpening: ChatOpening? = nil, onOpenSettings: (() -> Void)? = nil) {
        _viewModel = State(initialValue: KagentAgentSessionsViewModel(agent: agent))
        self.chatOpening = chatOpening ?? .ownChats(for: agent)
        self.onOpenSettings = onOpenSettings
    }

    init(
        viewModel: KagentAgentSessionsViewModel, chatOpening: ChatOpening? = nil, onOpenSettings: (() -> Void)? = nil
    ) {
        _viewModel = State(initialValue: viewModel)
        self.chatOpening = chatOpening ?? .ownChats(for: viewModel.agent)
        self.onOpenSettings = onOpenSettings
    }

    // MARK: - View

    var body: some View {
        content
            .navigationTitle(viewModel.agent.name)
#if os(macOS)
            .navigationSubtitle(viewModel.agent.id)
#else
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: startNewChat) {
                        Label(String(localized: "New Chat"), systemImage: "square.and.pencil")
                    }
                    .help(String(localized: "New Chat"))
                    .accessibilityLabel(String(localized: "New Chat"))
                    .disabled(viewModel.state == .signedOut)
                }
#if os(macOS)
                ToolbarItem(placement: .primaryAction) {
                    ToolbarRefreshButton(isRefreshing: viewModel.isRefreshing) {
                        viewModel.send(.refreshTapped)
                    }
                    .accessibilityLabel(String(localized: "Refresh Chats"))
                    .disabled(viewModel.state == .loading || viewModel.isRefreshing)
                }
#endif
            }
            .alert(
                String(localized: "Delete Chat?"),
                isPresented: Binding(
                    get: { sessionToDelete != nil },
                    set: { if !$0 { sessionToDelete = nil } }
                ),
                presenting: sessionToDelete
            ) { session in
                Button(String(localized: "Cancel"), role: .cancel) {
                    sessionToDelete = nil
                }
                Button(String(localized: "Delete"), role: .destructive) {
                    viewModel.send(.deleteRequested(sessionID: session.id))
                    sessionToDelete = nil
                }
            } message: { session in
                if viewModel.activity(sessionID: session.id) != nil {
                    Text(String(
                        localized: "This also stops the agent working in this chat. This action cannot be undone."
                    ))
                } else {
                    Text(String(localized: "Are you sure you want to delete this chat? This action cannot be undone."))
                }
            }
            .alert(
                String(localized: "Couldn't Delete Chat"),
                isPresented: Binding(
                    get: {
                        if case .delete = viewModel.actionFailure { return true }
                        return false
                    },
                    set: { if !$0, case .delete = viewModel.actionFailure { viewModel.actionFailure = nil } }
                )
            ) {
                Button(String(localized: "OK")) { viewModel.actionFailure = nil }
            } message: {
                if case .delete(let message) = viewModel.actionFailure {
                    Text(verbatim: message)
                }
            }
            .alert(
                String(localized: "Couldn't Stop Chat"),
                isPresented: Binding(
                    get: {
                        if case .stop = viewModel.actionFailure { return true }
                        return false
                    },
                    set: { if !$0, case .stop = viewModel.actionFailure { viewModel.actionFailure = nil } }
                )
            ) {
                Button(String(localized: "OK")) { viewModel.actionFailure = nil }
            } message: {
                if case .stop(let message) = viewModel.actionFailure {
                    Text(verbatim: message)
                }
            }
            .navigationDestination(item: $openChat) { route in
                if let session = route.session {
                    // New Chat opens the agent's unsaved chat on top of this one, so the chat
                    // being left keeps its turn and its rows.
                    KagentChatView(viewModel: chatOpening.session(session), onNewChat: startNewChat)
                } else {
                    KagentChatView(viewModel: chatOpening.newChat())
                }
            }
            .task {
                guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
                viewModel.send(.viewAppeared)
            }
    }
}

// MARK: - Private

private extension KagentAgentSessionsView {
    @ViewBuilder
    var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView()
                .accessibilityLabel(String(localized: "Loading chats..."))
                .tint(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded:
            sessionList
        case .empty:
            emptyState
        case .failed(let message):
            ContentUnavailableView {
                Label(String(localized: "Chats Unavailable"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: message)
            } actions: {
                Button(String(localized: "Retry")) {
                    viewModel.send(.retryTapped)
                }
            }
        case .signedOut:
            ContentUnavailableView {
                Label(String(localized: "Signed Out of kagent"), systemImage: "person.crop.circle.badge.xmark")
            } description: {
                Text(String(localized: "Sign in to the kagent server to chat with its agents."))
            } actions: {
                if let onOpenSettings {
                    Button(String(localized: "Open Settings"), action: onOpenSettings)
                }
            }
        }
    }

    var sessionList: some View {
        List {
            ForEach(viewModel.sections) { section in
                Section {
                    ForEach(section.sessions) { session in
                        Button {
                            openChat = KagentChatRoute(session: session)
                        } label: {
                            KagentSessionRow(session: session, activity: viewModel.activity(sessionID: session.id))
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isDeleting(sessionID: session.id))
                        .accessibilityHint(String(localized: "Opens this chat"))
                        .contextMenu {
                            rowActions(session)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            rowActions(session)
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                    }
                } header: {
                    ConversationSectionHeader(period: section.period)
                }
            }
        }
        .listStyle(.plain)
#if os(iOS)
        .frame(maxWidth: 900)
#endif
        .frame(maxWidth: .infinity)
#if os(iOS)
        .refreshable {
            await viewModel.refresh()
        }
#endif
    }

    var emptyState: some View {
        ContentUnavailableView {
            Label(String(localized: "No Chats"), systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text(String(localized: "Start a new chat with \(viewModel.agent.name)."))
        } actions: {
            Button(action: startNewChat) {
                Label(String(localized: "New Chat"), systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.top, 15)
            .padding(.horizontal)
        }
    }

    /// Stop and Delete, as the row's swipe actions and as its context menu: Stop cancels the turns
    /// the agent still has in the chat, on a row marked running or waiting; Delete removes the chat
    /// from the server after a confirmation, since it cannot be undone.
    @ViewBuilder
    func rowActions(_ session: KagentSessionSummary) -> some View {
        if viewModel.activity(sessionID: session.id) != nil {
            Button {
                viewModel.send(.stopRequested(sessionID: session.id))
            } label: {
                Label(String(localized: "Stop"), systemImage: "stop.fill")
            }
            .tint(.orange)
            .disabled(viewModel.isStopping(sessionID: session.id))
            .accessibilityLabel(String(localized: "Stop the agent in this chat"))
        }
        Button(role: .destructive) {
            sessionToDelete = session
        } label: {
            Label(String(localized: "Delete"), systemImage: "trash")
        }
        .disabled(viewModel.isDeleting(sessionID: session.id))
    }

    func startNewChat() {
        openChat = .newChat()
    }
}

// MARK: - KagentChatRoute

/// The chat a row or New Chat opens. Each New Chat is a route of its own, so it always opens empty.
private struct KagentChatRoute: Hashable, Identifiable {
    let id: String
    /// The session to reopen, or `nil` for a new chat.
    let session: KagentSessionSummary?

    init(session: KagentSessionSummary) {
        id = session.id
        self.session = session
    }

    private init(newChatID: String) {
        id = newChatID
        session = nil
    }

    static func newChat() -> KagentChatRoute {
        KagentChatRoute(newChatID: "new-\(UUID().uuidString)")
    }

    static func == (lhs: KagentChatRoute, rhs: KagentChatRoute) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

#if DEBUG
#Preview("Agent chats") {
    let viewModel = KagentAgentSessionsViewModel(
        agent: KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder"),
        repository: PreviewKagentRepository(),
        isSignedIn: { true }
    )
    NavigationStack {
        KagentAgentSessionsView(viewModel: viewModel)
    }
    .task { viewModel.send(.viewAppeared) }
}
#endif

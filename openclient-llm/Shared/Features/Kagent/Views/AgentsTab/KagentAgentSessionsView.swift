//
//  KagentAgentSessionsView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// An agent's chats, laid out like the Chats history: day sections, newest first, and New Chat in
/// the toolbar. A row reopens its session from the server; New Chat opens an empty chat whose
/// first message creates the session.
struct KagentAgentSessionsView: View {
    // MARK: - Properties

    @State private var viewModel: KagentAgentSessionsViewModel
    @State private var openChat: KagentChatRoute?

    /// Opens the app's Settings, which hold the kagent sign-in.
    private let onOpenSettings: (() -> Void)?

    // MARK: - Init

    init(agent: KagentAgentSummary, onOpenSettings: (() -> Void)? = nil) {
        _viewModel = State(initialValue: KagentAgentSessionsViewModel(agent: agent))
        self.onOpenSettings = onOpenSettings
    }

    init(viewModel: KagentAgentSessionsViewModel, onOpenSettings: (() -> Void)? = nil) {
        _viewModel = State(initialValue: viewModel)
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
            .navigationDestination(item: $openChat) { route in
                KagentChatView(agent: viewModel.agent, session: route.session)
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
                        .accessibilityHint(String(localized: "Opens this chat"))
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

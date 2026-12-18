//
//  KagentAgentsTabView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The Agents tab: the list of agents, then the chats of the agent that was selected. The beat
/// that asks what is running runs while this view is on screen or the Mac sidebar is watching, so
/// it keeps going while a chat list is pushed, and stops when the scene enters the background.
struct KagentAgentsTabView: View {
    // MARK: - Properties

    /// Owned by the app's home view, so the open chat and its turn outlive this view, which the
    /// Mac sidebar rebuilds each time it shows the tab.
    private let viewModel: KagentAgentsTabViewModel

    /// Opens the app's Settings, which hold the kagent sign-in.
    private let onOpenSettings: (() -> Void)?

    // MARK: - Init

    init(viewModel: KagentAgentsTabViewModel, onOpenSettings: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.onOpenSettings = onOpenSettings
    }

    // MARK: - View

    var body: some View {
        NavigationStack {
            KagentAgentsListContent(
                state: viewModel.state,
                isRefreshing: viewModel.isRefreshing,
                actions: .init(
                    send: { viewModel.send($0) },
                    refresh: { await viewModel.refresh() },
                    select: { viewModel.openAgent = $0 },
                    openSettings: { onOpenSettings?() },
                    activity: { viewModel.activity(agentID: $0) }
                )
            )
            .navigationDestination(item: selectedAgent) { selection in
                KagentAgentSessionsView(
                    agent: selection.agent,
                    chatOpening: .init(
                        session: { [viewModel] session in
                            viewModel.chat(for: session, agent: selection.agent)
                        },
                        newChat: { [viewModel] in viewModel.newChat(for: selection.agent) }
                    ),
                    onOpenSettings: onOpenSettings
                )
                .id(selection.agent.id)
            }
        }
        .task {
            guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
            viewModel.send(.viewAppeared)
        }
        .onDisappear {
            // The tab went away. Its chats stay open; only the asking about what is running
            // stops, unless the Mac sidebar is watching, and the tab reads again when it comes back.
            viewModel.send(.viewDisappeared)
        }
    }

    private var selectedAgent: Binding<SelectedAgent?> {
        Binding(
            get: { viewModel.openAgent.map(SelectedAgent.init) },
            set: { viewModel.openAgent = $0?.agent }
        )
    }
}

// MARK: - SelectedAgent

/// The agent whose chats are pushed. Identified by the agent's `namespace/name`, which is what
/// makes it a navigation destination.
private struct SelectedAgent: Hashable {
    let agent: KagentAgentSummary

    init(_ agent: KagentAgentSummary) {
        self.agent = agent
    }

    static func == (lhs: SelectedAgent, rhs: SelectedAgent) -> Bool {
        lhs.agent.id == rhs.agent.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(agent.id)
    }
}

#Preview {
    KagentAgentsTabView(viewModel: KagentAgentsTabViewModel())
}

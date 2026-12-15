//
//  KagentAgentsTabView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The Agents tab: the list of agents, then the chats of the agent that was selected.
struct KagentAgentsTabView: View {
    // MARK: - Properties

    @State private var viewModel = KagentAgentsTabViewModel()
    @State private var selectedAgent: SelectedAgent?

    /// Opens the app's Settings, which hold the kagent sign-in.
    private let onOpenSettings: (() -> Void)?

    // MARK: - Init

    init(onOpenSettings: (() -> Void)? = nil) {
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
                    select: { selectedAgent = SelectedAgent($0) },
                    openSettings: { onOpenSettings?() }
                )
            )
            .navigationDestination(item: $selectedAgent) { selection in
                KagentAgentSessionsView(agent: selection.agent, onOpenSettings: onOpenSettings)
            }
        }
        .onChange(of: viewModel.hasSession) {
            // The open chats belong to the session that ended, like the list behind them.
            selectedAgent = nil
            viewModel.send(.sessionChanged)
        }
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
    KagentAgentsTabView()
}

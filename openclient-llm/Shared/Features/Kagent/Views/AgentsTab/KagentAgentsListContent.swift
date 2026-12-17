//
//  KagentAgentsListContent.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// Renders the Agents tab from a state snapshot, so previews need no live services.
struct KagentAgentsListContent: View {
    // MARK: - Types

    struct Actions {
        var send: (KagentAgentsTabViewModel.Event) -> Void
        var refresh: () async -> Void
        var select: (KagentAgentSummary) -> Void
        var openSettings: () -> Void
        /// An agent's sessions that are running or waiting, by the agent's `namespace/name`. It is
        /// read while the list renders, so the rows change when the answer does.
        var activity: (String) -> [KagentActiveSession] = { _ in [] }

        static let none = Actions(
            send: { _ in },
            refresh: {},
            select: { _ in },
            openSettings: {}
        )
    }

    // MARK: - Properties

    let state: KagentAgentsTabViewModel.State
    let isRefreshing: Bool
    var actions: Actions = .none

    // MARK: - View

    var body: some View {
        content
            .navigationTitle(KagentAgentsTabVisibility.title)
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    ToolbarRefreshButton(isRefreshing: isRefreshing) {
                        actions.send(.refreshTapped)
                    }
                    .accessibilityLabel(String(localized: "Refresh Agents"))
                    .disabled(state == .loading || isRefreshing)
                }
            }
    }
}

// MARK: - Private

private extension KagentAgentsListContent {
    @ViewBuilder
    var content: some View {
        switch state {
        case .loading:
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(String(localized: "Loading Agents"))
        case .loaded(let agents):
            agentsList(agents)
        case .empty, .failed, .signedOut:
            KagentAgentsStatusView(state: state, actions: actions)
        }
    }

    func agentsList(_ agents: [KagentAgentSummary]) -> some View {
        let showsNamespace = Set(agents.map(\.namespace)).count > 1
        return List {
            ForEach(agents) { agent in
                Button {
                    actions.select(agent)
                } label: {
                    KagentAgentRow(
                        agent: agent, showsNamespace: showsNamespace,
                        activity: KagentAgentActivity(sessions: actions.activity(agent.id))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: "Shows your chats with this agent"))
            }
        }
        .refreshable {
            await actions.refresh()
        }
    }
}

#Preview {
    NavigationStack {
        KagentAgentsListContent(
            state: .loaded([
                KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer",
                                  description: "Reviews pull requests and flags risky changes."),
                KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
            ]),
            isRefreshing: false
        )
    }
}

#Preview {
    let reviewer = KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer",
                                      description: "Reviews pull requests and flags risky changes.")
    let coder = KagentAgentSummary(id: "default/coder", namespace: "default", name: "Coder")
    let support = KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    return NavigationStack {
        KagentAgentsListContent(
            state: .loaded([reviewer, coder, support]),
            isRefreshing: false,
            actions: .init(
                send: { _ in }, refresh: {}, select: { _ in }, openSettings: {},
                activity: { agentID in
                    switch agentID {
                    case coder.id:
                        return [KagentActiveSession(sessionID: "c-1", state: .working),
                                KagentActiveSession(sessionID: "c-2", state: .working)]
                    case support.id:
                        return [KagentActiveSession(sessionID: "s-1", state: .inputRequired)]
                    default:
                        return []
                    }
                }
            )
        )
    }
}

#Preview {
    NavigationStack {
        KagentAgentsListContent(state: .signedOut, isRefreshing: false)
    }
}

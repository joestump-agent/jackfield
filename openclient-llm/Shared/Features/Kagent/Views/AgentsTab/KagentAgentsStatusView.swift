//
//  KagentAgentsStatusView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The Agents tab when there is no list to show: no agents, a failed load, or no kagent session.
struct KagentAgentsStatusView: View {
    // MARK: - Properties

    let state: KagentAgentsTabViewModel.State
    var actions: KagentAgentsListContent.Actions = .none

    // MARK: - View

    var body: some View {
        switch state {
        case .empty:
            ContentUnavailableView {
                Label(String(localized: "No Agents"), systemImage: KagentAgentsTabVisibility.symbol)
            } description: {
                Text(String(localized: "The kagent server has no agents you can chat with yet."))
            }
        case .failed(let message):
            ContentUnavailableView {
                Label(String(localized: "Agents Unavailable"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: message)
            } actions: {
                Button(String(localized: "Retry")) {
                    actions.send(.retryTapped)
                }
            }
        case .signedOut:
            ContentUnavailableView {
                Label(String(localized: "Signed Out of kagent"), systemImage: "person.crop.circle.badge.xmark")
            } description: {
                Text(String(localized: "Sign in to the kagent server to chat with its agents."))
            } actions: {
                Button(String(localized: "Open Settings")) {
                    actions.openSettings()
                }
            }
        case .loading, .loaded:
            EmptyView()
        }
    }
}

#Preview {
    KagentAgentsStatusView(state: .failed("The kagent server is temporarily unavailable. Try again."))
}

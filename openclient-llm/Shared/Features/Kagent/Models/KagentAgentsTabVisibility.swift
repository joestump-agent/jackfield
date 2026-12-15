//
//  KagentAgentsTabVisibility.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Where the Agents tab is offered: the iPhone and iPad tab bar and the Mac sidebar.
nonisolated enum KagentAgentsTabVisibility {
    static let title = String(localized: "Agents")
    static let symbol = "person.2"

    /// The tab is offered only for a signed-in kagent session, so a user who never configured
    /// kagent never sees it.
    static func isShown(isSignedIn: Bool) -> Bool {
        isSignedIn
    }

    /// The selection to show. The Agents tab cannot stay selected once it is gone: the tab bar
    /// has no such tab to highlight, so the selection falls back to the first tab.
    static func selection<Value: Equatable>(
        selected: Value,
        agents: Value,
        fallback: Value,
        isSignedIn: Bool
    ) -> Value {
        guard selected == agents, !isShown(isSignedIn: isSignedIn) else { return selected }
        return fallback
    }
}

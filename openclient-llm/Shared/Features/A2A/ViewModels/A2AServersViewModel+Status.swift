//
//  A2AServersViewModel+Status.swift
//  openclient-llm
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension A2AServersViewModel {
    /// The saved agent with the id, while the list holds it.
    func entry(agentID: String) -> A2AAgentCatalogEntry? {
        guard case .loaded(let agents) = state else { return nil }
        return agents.first { $0.id == agentID }
    }

    /// The one line an agent's row and details page show about its sign-in.
    func signInStatus(for record: A2AAgentRecord) -> String {
        let isSignedIn = signedInAgentIDs.contains(record.id)
        switch record.authentication {
        case .none:
            return String(localized: "No sign-in needed")
        case .apiKey, .bearerToken:
            return isSignedIn ? String(localized: "Credential saved") : String(localized: "No credential saved")
        case .openIDConnect:
            guard isSignedIn else { return String(localized: "Not signed in") }
            guard let principal = principals[record.id] else { return String(localized: "Signed in") }
            return String(localized: "Signed in as \(principal)")
        }
    }

    /// Whether the details page offers Sign Out: the agent holds a credential to remove.
    func offersSignOut(for record: A2AAgentRecord) -> Bool {
        record.authentication != .none && signedInAgentIDs.contains(record.id)
    }
}

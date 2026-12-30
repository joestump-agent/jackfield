//
//  A2AToolResolver.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AToolResolver

/// Decides what the A2A tools answer before anything reaches the network: which agents
/// `list_a2a_agents` reports with which permission, and whether `call_a2a_agent` may proceed for
/// one of them. It is pure — it reads the saved agents, the permission set for each agent, and the
/// sign-in state, and it changes nothing.
///
/// The permission rules, decided per agent before any network call:
/// - `deny` stops the call with `permissionDenied`.
/// - An agent whose card names a sign-in stops the call with `notSignedIn` while the user holds no
///   valid credential for it.
/// - `ask` and `alwaysAllow` proceed; the caller decides whether `ask` first puts the question to
///   the user.
nonisolated struct A2AToolResolver: Sendable {
    /// The saved agents, in the order the catalog lists them.
    let agents: [A2AAgentRecord]
    /// The permission set for one agent, by agent id.
    let permissionFor: @Sendable (String) -> MCPToolPermission
    /// Whether the user holds a valid sign-in for one agent.
    let isSignedIn: @Sendable (A2AAgentRecord) -> Bool

    init(
        agents: [A2AAgentRecord],
        permissionFor: @escaping @Sendable (String) -> MCPToolPermission = { _ in .ask },
        isSignedIn: @escaping @Sendable (A2AAgentRecord) -> Bool = { _ in false }
    ) {
        self.agents = agents
        self.permissionFor = permissionFor
        self.isSignedIn = isSignedIn
    }

    // MARK: - list_a2a_agents

    /// The payload of `list_a2a_agents`: every saved agent with its skills and its permission.
    func agentsList() -> A2AAgentsListOutput {
        A2AAgentsListOutput(agents: agents.map { record in
            A2AToolAgentSummary(
                entry: A2AAgentCatalogEntry(id: record.id, record: record),
                permission: permissionFor(record.id)
            )
        })
    }

    // MARK: - call_a2a_agent

    /// The agent `call_a2a_agent` may proceed for, decided before any network call.
    /// - Throws: `A2AToolError.agentNotFound` when no saved agent carries the id,
    ///   `A2AToolError.permissionDenied` when its permission is `deny`, and
    ///   `A2AToolError.notSignedIn` when its card names a sign-in the user does not hold.
    func resolve(agentId: String) throws -> A2AAgentRecord {
        guard let record = agents.record(named: agentId) else {
            throw A2AToolError.agentNotFound
        }
        switch permissionFor(record.id) {
        case .deny:
            throw A2AToolError.permissionDenied
        case .ask, .alwaysAllow:
            break
        }
        guard record.authentication == .none || isSignedIn(record) else {
            throw A2AToolError.notSignedIn
        }
        return record
    }
}

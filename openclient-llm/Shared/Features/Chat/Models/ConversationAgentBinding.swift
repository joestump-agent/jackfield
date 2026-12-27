//
//  ConversationAgentBinding.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - ConversationAgentBinding

/// The binding of an agent chat, keyed by conversation id so it survives an older build rewriting
/// the synced conversation. A2A chats use the agent's local id and `contextID`; `sessionID` and
/// `signInID` belong to the legacy kagent mirror and are cleared by its migration.
nonisolated struct ConversationAgentBinding: Codable, Equatable, Sendable {
    static let fileName = "ConversationAgentBindings.json"
    static let recordsDirectory = "ConversationAgentBindings"

    let conversationId: UUID
    /// The bound agent, as `namespace/name`.
    let agentID: String
    /// The agent session backing this chat; nil until the first message creates one.
    let sessionID: String?
    /// The A2A context backing this chat; nil until the agent's first answer names one.
    let contextID: String?
    /// The A2A task of the turn this chat last saw, when it named one.
    let lastTaskID: String?
    /// The card URL of the bound A2A agent. A device that added the same agent independently
    /// derives the same agent id from the card, and this URL finds the agent even while the
    /// conversation still names an id another device's store gave it.
    let cardURL: String?
    /// The sign-in the binding belongs to: the kagent server's address and the principal's
    /// subject, from the legacy kagent sign-in. The reconcile removes a chat whose
    /// session the server no longer holds only for the sign-in its binding names, so a device signed
    /// into another account or server leaves it alone. nil until a reconcile under the chat's own
    /// sign-in has seen the session.
    let signInID: String?
    let updatedAt: Date

    init(
        conversationId: UUID,
        agentID: String,
        sessionID: String? = nil,
        contextID: String? = nil,
        lastTaskID: String? = nil,
        cardURL: String? = nil,
        signInID: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.conversationId = conversationId
        self.agentID = agentID
        self.sessionID = sessionID
        self.contextID = contextID
        self.lastTaskID = lastTaskID
        self.cardURL = cardURL
        self.signInID = signInID
        self.updatedAt = updatedAt
    }
}

// MARK: - Legacy kagent Target

extension Conversation {
    /// The kagent agent a pre-migration chat opens with. A2A targets deliberately do not use this
    /// adapter: their id belongs to an agent added through `A2AAgentStore`.
    var kagentChatTarget: KagentAgentSummary? {
        guard let agentID = kagentAgentID else { return nil }
        guard let slash = agentID.firstIndex(of: "/"),
              !agentID[..<slash].isEmpty, !agentID[agentID.index(after: slash)...].isEmpty else {
            return KagentAgentSummary(id: agentID, namespace: agentID, name: agentID)
        }
        let namespace = String(agentID[..<slash])
        let name = String(agentID[agentID.index(after: slash)...])
        return KagentAgentSummary(id: agentID, namespace: namespace, name: name)
    }
}

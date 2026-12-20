//
//  ConversationAgentBinding.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - ConversationAgentBinding

/// The session binding of an agent chat: which kagent agent and session back the conversation,
/// keyed by conversation id so it survives an older build rewriting the synced conversation.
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
    /// The sign-in the binding belongs to: the kagent server's address and the principal's
    /// subject, as `KagentAuthManager.signInID` writes them. The reconcile removes a chat whose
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
        signInID: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.conversationId = conversationId
        self.agentID = agentID
        self.sessionID = sessionID
        self.contextID = contextID
        self.lastTaskID = lastTaskID
        self.signInID = signInID
        self.updatedAt = updatedAt
    }
}

// MARK: - Conversation Target

extension Conversation {
    /// Reserved model id prefix marking a conversation as an agent chat. No chat server lists a
    /// model under this prefix, so an older build shows an unknown model instead of sending the
    /// chat to the chat server.
    static let agentModelIDPrefix = "kagent:"

    static func agentModelID(for agentID: String) -> String {
        "\(agentModelIDPrefix)\(agentID)"
    }

    var isAgentChat: Bool {
        modelId.hasPrefix(Self.agentModelIDPrefix)
    }

    /// The bound agent's `namespace/name`, or nil for model chats.
    var agentID: String? {
        guard isAgentChat else { return nil }
        let agentID = modelId.dropFirst(Self.agentModelIDPrefix.count)
        return agentID.isEmpty ? nil : String(agentID)
    }

    /// The agent an agent chat opens with, or nil for a model chat. The id is the agent's
    /// `namespace/name`; one that does not split into both still names an agent, as a whole, so
    /// the chat opens with that agent rather than as a model chat, which would send to the chat
    /// server under the reserved id and rewrite it with a real model.
    var agentChatTarget: KagentAgentSummary? {
        guard let agentID else { return nil }
        guard let slash = agentID.firstIndex(of: "/"),
              !agentID[..<slash].isEmpty, !agentID[agentID.index(after: slash)...].isEmpty else {
            return KagentAgentSummary(id: agentID, namespace: agentID, name: agentID)
        }
        let namespace = String(agentID[..<slash])
        let name = String(agentID[agentID.index(after: slash)...])
        return KagentAgentSummary(id: agentID, namespace: namespace, name: name)
    }

    /// The bound agent's name, the last segment of its `namespace/name`, for the places that name a
    /// chat's target without the server's agents: the widgets.
    var agentName: String? {
        agentID?.split(separator: "/").last.map(String.init)
    }
}

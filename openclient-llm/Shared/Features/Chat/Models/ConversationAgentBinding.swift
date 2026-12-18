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
    /// The A2A task of the turn this chat last saw, when it named one.
    let lastTaskID: String?
    let updatedAt: Date

    init(
        conversationId: UUID,
        agentID: String,
        sessionID: String? = nil,
        lastTaskID: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.conversationId = conversationId
        self.agentID = agentID
        self.sessionID = sessionID
        self.lastTaskID = lastTaskID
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
}

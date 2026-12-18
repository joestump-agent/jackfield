//
//  ConversationListViewModel+AgentChats.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Agent chats in recents

extension ConversationListViewModel {
    /// Reads what the agent chats in the list need that model chats do not: the session each is
    /// bound to, the sessions' lifecycle states, and what the server says is running or waiting.
    /// Running state is asked only for the agents the list holds chats with.
    func reloadAgentChatsState() {
        guard case .loaded(let loaded) = state else { return }
        let hasAgentChats = loaded.conversations.contains { $0.isAgentChat }
        let conversations = loaded.conversations
        agentReconcileTask?.cancel()
        guard hasAgentChats else {
            agentReconcileTask = Task { [weak self] in
                self?.agentBindings = [:]
                self?.agentSessions = [:]
                self?.agentActivity = [:]
            }
            return
        }
        agentReconcileTask = Task { [weak self] in
            guard let self else { return }
            do {
                let bindings = try await self.agentConversationRepository.loadAgentBindings()
                let sessions = try await self.makeKagentRepository().listSessions(agentID: nil)
                let conversationsByID = Set(conversations.map(\.id))
                var bindingsByConversation: [UUID: ConversationAgentBinding] = [:]
                for binding in bindings where conversationsByID.contains(binding.conversationId) {
                    bindingsByConversation[binding.conversationId] = binding
                }
                var agentIDs = Set(bindingsByConversation.values.map(\.agentID))
                for conversation in conversations {
                    if let agentID = conversation.agentID { agentIDs.insert(agentID) }
                }
                var activity: [String: [KagentActiveSession]] = [:]
                for agentID in agentIDs {
                    activity[agentID] = (try? await self.makeKagentRepository().activeSessions(agentID: agentID)) ?? []
                }
                guard !Task.isCancelled else { return }
                self.agentBindings = bindingsByConversation
                self.agentSessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
                self.agentActivity = activity
            } catch {
                // A failed read leaves the rows what they had: the marks and badges stay until
                // the next read, and nothing is stripped because the server did not answer.
            }
        }
    }

    /// The session a recents row shows for an agent chat, when the list knows its binding.
    func agentSession(for conversation: Conversation) -> KagentSessionSummary? {
        guard let sessionID = agentBindings[conversation.id]?.sessionID else { return nil }
        return agentSessions[sessionID]
    }

    /// What the server says is running or waiting in an agent chat's session.
    func agentActivity(for conversation: Conversation) -> KagentActiveSession? {
        guard let binding = agentBindings[conversation.id] else { return nil }
        return agentActivity[binding.agentID]?.first { $0.sessionID == binding.sessionID }
    }
}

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
        let conversations = loaded.conversations
        agentReconcileTask?.cancel()
        let kagentConversations = conversations.filter(\.isKagentChat)
        guard !kagentConversations.isEmpty else {
            agentReconcileTask = Task { [weak self] in
                self?.agentBindings = [:]
                self?.agentSessions = [:]
                self?.agentActivity = [:]
            }
            return
        }
        agentReconcileTask = Task { [weak self] in
            guard let self else { return }
            // The bindings are the device's own and are published whether or not the server
            // answers: a delete needs the session id to send `deleteSession` for, offline or not,
            // and a delete that only reaches the device comes back with the next reconcile.
            guard let bindings = try? await self.agentConversationRepository.loadAgentBindings(),
                  !Task.isCancelled else { return }
            let conversationIDs = Set(conversations.map(\.id))
            var bindingsByConversation: [UUID: ConversationAgentBinding] = [:]
            for binding in bindings where conversationIDs.contains(binding.conversationId) {
                bindingsByConversation[binding.conversationId] = binding
            }
            self.agentBindings = bindingsByConversation
            let agentIDs = kagentAgentIDs(
                conversations: kagentConversations,
                bindings: Array(bindingsByConversation.values)
            )
            do {
                let repository = self.makeKagentRepository()
                let sessions = try await repository.listSessions(agentID: nil)
                // What the server answers replaces what the list had, and what it does not answer
                // leaves it, so a dropped read does not report a run stopped.
                var activity = self.agentActivity.filter { agentIDs.contains($0.key) }
                for agentID in agentIDs {
                    if let answer = try? await repository.activeSessions(agentID: agentID) {
                        activity[agentID] = answer
                    }
                }
                guard !Task.isCancelled else { return }
                self.agentSessions = Dictionary(
                    sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
                )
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

    private func kagentAgentIDs(
        conversations: [Conversation],
        bindings: [ConversationAgentBinding]
    ) -> Set<String> {
        let conversationIDs = Set(conversations.map(\.id))
        var agentIDs = Set(bindings.filter { conversationIDs.contains($0.conversationId) }.map(\.agentID))
        for conversation in conversations {
            if let agentID = conversation.kagentAgentID { agentIDs.insert(agentID) }
        }
        return agentIDs
    }
}

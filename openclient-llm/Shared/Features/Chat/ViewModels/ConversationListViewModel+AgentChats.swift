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
        guard conversations.contains(where: { $0.isAgentChat }) else {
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
            var agentIDs = Set(bindingsByConversation.values.map(\.agentID))
            for conversation in conversations {
                if let agentID = conversation.agentID { agentIDs.insert(agentID) }
            }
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
                // The A2A running and waiting marks, derived per context from the contexts' tasks.
                // A context holds one chat and its mark is one mark; two contexts of one agent
                // each read as running or waiting on their own, however many agents share a server.
                if let a2a = await self.readA2AContextActivity() {
                    self.a2aContextActivity = a2a
                }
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
        if let contextID = binding.contextID, let a2a = a2aContextActivity[contextID] {
            return KagentActiveSession(
                sessionID: contextID,
                state: a2a.isWaitingForUser ? .inputRequired : .working,
                taskIDs: a2a.taskIDs
            )
        }
        return agentActivity[binding.agentID]?.first { $0.sessionID == binding.sessionID }
    }

    /// Reads the running and waiting state of every A2A context from the A2A client's `ListTasks`,
    /// or `nil` when no A2A repository is configured. Each task's state names what its context is
    /// doing, so two contexts of one agent each get their own mark.
    private func readA2AContextActivity() async -> [String: A2AContextActivity]? {
        guard let repository = makeA2ARepository() else { return nil }
        var query = A2ATaskQuery()
        query.includeArtifacts = false
        guard let tasks = try? await repository.listTasks(query) else { return nil }
        return A2AContextActivity.derive(from: tasks)
    }
}

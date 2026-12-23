//
//  ConversationListViewModel+AgentChats.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Agent chats in recents

extension ConversationListViewModel {
    /// Reads what the agent chats in the list need that model chats do not: the A2A context each
    /// is bound to, the contexts the server groups its tasks into, and what the tasks' states say
    /// is running or waiting. Contexts are asked only for the agents the list holds chats with.
    func reloadAgentChatsState() {
        guard case .loaded(let loaded) = state else { return }
        let conversations = loaded.conversations
        agentReconcileTask?.cancel()
        guard conversations.contains(where: { $0.isAgentChat }) else {
            agentReconcileTask = Task { [weak self] in
                self?.agentBindings = [:]
                self?.agentSessions = [:]
                self?.agentActivity = [:]
                self?.a2aContextActivity = [:]
                self?.agentContextChats = [:]
            }
            return
        }
        agentReconcileTask = Task { [weak self] in
            guard let self else { return }
            // The bindings are the device's own and are published whether or not the server
            // answers: a delete needs the context to keep the chat's place, offline or not, and a
            // context the server no longer returns leaves the local conversation in place, because
            // A2A has no call that says a context was deleted.
            guard let bindings = try? await self.agentConversationRepository.loadAgentBindings(),
                  !Task.isCancelled else { return }
            let conversationIDs = Set(conversations.map(\.id))
            let bindingsByConversation = Self.bindingsByConversation(bindings, in: conversationIDs)
            self.agentBindings = bindingsByConversation
            var agentIDs = Set(bindingsByConversation.values.map(\.agentID))
            let addedAgentIDs = Set(self.a2aAgentStore.listAgents().map(\.id))
            for conversation in conversations {
                if let agentID = conversation.agentID, addedAgentIDs.contains(agentID) {
                    agentIDs.insert(agentID)
                }
            }
            var contextChats: [String: [A2AContextChat]] = [:]
            for agentID in agentIDs.sorted() {
                do {
                    let repository = try await self.makeA2ARepository(agentID)
                    contextChats[agentID] = try await A2AChatListUseCase(repository: repository).execute()
                } catch {
                    // A failed read leaves that agent's contexts what they had: the marks and
                    // badges stay until the next read, and nothing is stripped because the server
                    // did not answer.
                }
            }
            guard !Task.isCancelled else { return }
            self.agentContextChats = contextChats
            self.publishAgentChatState(contextChats)
            // A first turn can name its context and bind the open chat while every agent was
            // being read. The bindings are read again so the reconcile skips a context the
            // binding now names, instead of giving it a second conversation.
            let currentBindings = (try? await self.agentConversationRepository.loadAgentBindings()) ?? bindings
            self.agentBindings = Self.bindingsByConversation(currentBindings, in: conversationIDs)
            await self.createMissingA2AContextConversations(contextChats, bindings: currentBindings)
        }
    }

    /// The bindings whose conversation is in the list, keyed by that conversation.
    private static func bindingsByConversation(
        _ bindings: [ConversationAgentBinding],
        in conversationIDs: Set<UUID>
    ) -> [UUID: ConversationAgentBinding] {
        var byConversation: [UUID: ConversationAgentBinding] = [:]
        for binding in bindings where conversationIDs.contains(binding.conversationId) {
            byConversation[binding.conversationId] = binding
        }
        return byConversation
    }

    /// Builds the session rows and the running/waiting activity from the grouped contexts. The
    /// running and waiting marks come from the tasks' states: a context whose tasks include one
    /// waiting for the user is waiting, and one whose tasks only run is running.
    private func publishAgentChatState(_ contextChats: [String: [A2AContextChat]]) {
        var sessions: [String: KagentSessionSummary] = [:]
        var activity: [String: [KagentActiveSession]] = [:]
        var contextActivity: [String: A2AContextActivity] = [:]
        for (agentID, chats) in contextChats {
            var agentActivityEntries: [KagentActiveSession] = []
            for chat in chats {
                sessions[chat.contextID] = KagentSessionSummary(
                    id: chat.contextID,
                    agentID: agentID,
                    name: chat.suggestedTitle,
                    state: .ready,
                    updatedAt: chat.newestTimestamp,
                    failureMessage: nil
                )
                if let active = Self.activeSession(for: chat) {
                    agentActivityEntries.append(active)
                }
                if let a2a = A2AContextActivity.derive(contextID: chat.contextID, from: chat.tasks) {
                    contextActivity[chat.contextID] = a2a
                }
            }
            activity[agentID] = agentActivityEntries.sorted { $0.sessionID < $1.sessionID }
        }
        agentSessions = sessions
        agentActivity = activity
        a2aContextActivity = contextActivity
    }

    /// Creates a local conversation for every context the server lists that the device does not
    /// already bind, and keeps one conversation per agent context. Contexts the server no longer
    /// returns are not removed, because A2A exposes no deletion signal for them. Posts
    /// `.conversationDidUpdate` when it created or merged one: the list reloads on that post and a
    /// reload reconciles again, so posting on every pass reloaded and re-read every agent in an
    /// endless loop while any agent chat was in recents.
    private func createMissingA2AContextConversations(
        _ contextChats: [String: [A2AContextChat]],
        bindings: [ConversationAgentBinding]
    ) async {
        let localConversations = (try? await agentConversationRepository.loadLocal()) ?? []
        let conversationsByID = Dictionary(
            localConversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let didMerge = await mergeDuplicateContextConversations(
            bindings: bindings, conversationsByID: conversationsByID
        )
        var contextKeys = Set(bindings.compactMap { binding -> String? in
            guard let contextID = binding.contextID ?? binding.sessionID else { return nil }
            return "\(binding.agentID)|\(contextID)"
        })
        var createdConversation = false
        for (agentID, chats) in contextChats {
            let cardURL = a2aAgentStore.listAgents().record(named: agentID)?.cardURL
            for chat in chats {
                let key = "\(agentID)|\(chat.contextID)"
                guard !contextKeys.contains(key) else { continue }
                let saved: Conversation
                do {
                    saved = try await agentConversationRepository.save(Conversation(
                        title: chat.suggestedTitle,
                        modelId: Conversation.agentModelID(for: agentID),
                        updatedAt: chat.newestTimestamp ?? Date()
                    ))
                } catch {
                    LogManager.error("A2A context conversation reconciliation failed category=chat")
                    continue
                }
                do {
                    try await agentConversationRepository.saveAgentBinding(ConversationAgentBinding(
                        conversationId: saved.id,
                        agentID: agentID,
                        contextID: chat.contextID,
                        lastTaskID: chat.tasks.first?.id,
                        cardURL: cardURL
                    ))
                } catch {
                    // Without its binding the next pass would not see this context as bound and would
                    // create it again, once per reload, so the unbound copy is taken back out.
                    LogManager.error("A2A context binding save failed category=chat")
                    try? await agentConversationRepository.delete(saved.id)
                    continue
                }
                SpotlightManager.index(saved)
                createdConversation = true
                contextKeys.insert(key)
            }
        }
        guard createdConversation || didMerge else { return }
        NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
    }

    /// One conversation per agent context. Two devices, or a first turn that made its context
    /// while a reconcile ran, can each give a context a conversation. The one with the most
    /// messages stays and the others go, as the kagent reconcile does for sessions.
    private func mergeDuplicateContextConversations(
        bindings: [ConversationAgentBinding],
        conversationsByID: [UUID: Conversation]
    ) async -> Bool {
        var candidatesByContext: [String: [ConversationAgentBinding]] = [:]
        for binding in bindings {
            guard let contextID = binding.contextID ?? binding.sessionID,
                  conversationsByID[binding.conversationId] != nil else { continue }
            candidatesByContext["\(binding.agentID)|\(contextID)", default: []].append(binding)
        }
        var didMerge = false
        for candidates in candidatesByContext.values where candidates.count > 1 {
            let kept = candidates.max { lhs, rhs in
                let left = conversationsByID[lhs.conversationId]?.messages.count ?? 0
                let right = conversationsByID[rhs.conversationId]?.messages.count ?? 0
                return left == right ? lhs.updatedAt < rhs.updatedAt : left < right
            }
            guard let kept else { continue }
            for binding in candidates where binding.conversationId != kept.conversationId {
                do {
                    try await agentConversationRepository.delete(binding.conversationId)
                    SpotlightManager.deindex(id: binding.conversationId)
                    didMerge = true
                } catch {
                    LogManager.error("A2A context conversation merge failed category=chat")
                }
            }
        }
        return didMerge
    }

    /// The session a recents row shows for an agent chat, when the list knows its binding. The
    /// context the binding names is the session the row shows; the session id is the fallback for a
    /// binding written before contexts were captured.
    func agentSession(for conversation: Conversation) -> KagentSessionSummary? {
        guard let binding = agentBindings[conversation.id] else { return nil }
        let key = binding.contextID ?? binding.sessionID
        guard let key else { return nil }
        return agentSessions[key]
    }

    /// What the server says is running or waiting in an agent chat's context.
    func agentActivity(for conversation: Conversation) -> KagentActiveSession? {
        guard let binding = agentBindings[conversation.id] else { return nil }
        let key = binding.contextID ?? binding.sessionID
        return agentActivity[binding.agentID]?.first { $0.sessionID == key }
    }

    /// The session's unfinished claim on a context, derived from the context's tasks' states. A
    /// task waiting for the user marks the context waiting, and one that only runs marks it
    /// running; a context whose tasks have all settled claims nothing.
    private static func activeSession(for chat: A2AContextChat) -> KagentActiveSession? {
        let waiting = chat.tasks.first { $0.status.state.isWaitingForUser }
        let running = chat.tasks.first { $0.status.state.isRunning }
        let state: KagentTurnState?
        if let waiting {
            state = waiting.status.state == .authRequired ? .authRequired : .inputRequired
        } else if let running {
            state = running.status.state == .submitted ? .submitted : .working
        } else {
            state = nil
        }
        guard let state else { return nil }
        let taskIDs = chat.tasks.map(\.id).filter { !$0.isEmpty }
        return KagentActiveSession(sessionID: chat.contextID, state: state, taskIDs: taskIDs)
    }
}

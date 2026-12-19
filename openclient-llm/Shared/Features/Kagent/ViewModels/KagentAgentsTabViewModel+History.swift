//
//  KagentAgentsTabViewModel+History.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The chats the tab keeps, one per session, and the local history of the server's sessions.
extension KagentAgentsTabViewModel {
    /// The chat for one of an agent's sessions: the one the tab opened before, or a new one for
    /// that session. Without a session, the agent's unsaved new chat, one per agent.
    func chat(for agent: KagentAgentSummary, session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        if let session {
            if let chat = chats[session.id] { return chat }
            let chat = makeChat(agent, session)
            chats[session.id] = chat
            noteChatRegistered(chat)
            return chat
        }
        if let chat = newChats[agent.id] { return chat }
        let chat = makeChat(agent, nil)
        newChats[agent.id] = chat
        noteChatRegistered(chat)
        return chat
    }

    /// The chat for a conversation the Chats history holds: the one already open for it, or for
    /// the session it is bound to, or a new one for that conversation. A history row's chat is kept
    /// here as the tab's own are, so a session has one chat and the stream cap counts it.
    func chat(for agent: KagentAgentSummary, conversation: Conversation) -> KagentChatViewModel {
        if let chat = chatsByConversation[conversation.id] { return chat }
        if let sessionID = boundSessionIDs[conversation.id], let chat = chats[sessionID] {
            chatsByConversation[conversation.id] = chat
            return chat
        }
        let chat = makeConversationChat(agent, conversation)
        chatsByConversation[conversation.id] = chat
        noteChatRegistered(chat)
        return chat
    }

    /// Waits until the reconciliation of the server's sessions into local conversations, if one
    /// is in flight, has settled.
    func settleHistoryReconciliation() async {
        await historyReconcileTask?.value
    }

    /// Gives every session the server holds a local conversation and binding, keeps one
    /// conversation per session, and removes the conversations of sessions the server deleted.
    /// Runs on load, so a session started in the kagent UI or on another device shows up in
    /// recents.
    func reconcileAgentChatHistory() {
        historyReconcileTask?.cancel()
        historyReconcileTask = Task { [weak self] in
            await self?.reconcileAgentChatHistoryNow()
        }
    }

    /// The session each bound conversation names, by conversation id.
    nonisolated static func sessionIDsByConversation(
        _ bindings: [ConversationAgentBinding]
    ) -> [UUID: String] {
        Dictionary(
            bindings.compactMap { binding in binding.sessionID.map { (binding.conversationId, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }
}

// MARK: - Reconciliation

private extension KagentAgentsTabViewModel {
    func reconcileAgentChatHistoryNow() async {
        guard let repository, isSignedIn() else { return }
        // The sign-in is read before the first wait: one that lands while the server is asked
        // would have the previous account's sessions and bindings recorded under the new sign-in,
        // which a later reconcile then reads as deletions.
        let currentSignInID = signInID()
        func isStale() -> Bool {
            Task.isCancelled || (self.repository as AnyObject?) !== (repository as AnyObject)
                || signInID() != currentSignInID
        }
        do {
            let sessions = try await repository.listSessions(agentID: nil)
            guard !isStale() else { return }
            let bindings = try await conversationRepository.loadAgentBindings()
            let conversations = try await conversationRepository.loadLocal()
            guard !isStale() else { return }
            var conversationsByID = Dictionary(
                conversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
            )
            boundSessionIDs = Self.sessionIDsByConversation(bindings)
            let liveSessionIDs = Set(sessions.filter { $0.state != .deleted }.map(\.id))
            let bound = try await bindUnboundSessions(
                in: sessions, live: liveSessionIDs, bindings: bindings,
                conversationsByID: &conversationsByID, signInID: currentSignInID
            )
            guard !isStale() else { return }
            let removed = try await removeConversationsOfDeletedSessions(
                bindings: bindings, live: liveSessionIDs, conversationsByID: conversationsByID,
                signInID: currentSignInID
            )
            let kept = try await keepOneConversationPerSession(
                bindings: bindings, live: liveSessionIDs, conversationsByID: conversationsByID
            )
            if bound || removed || kept {
                // What the passes left is what a history row's chat is found through.
                let remaining = try await conversationRepository.loadAgentBindings()
                boundSessionIDs = Self.sessionIDsByConversation(remaining)
                await settleOpenChats(on: remaining)
                NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
            }
        } catch {
            LogManager.error("Kagent chat history reconciliation failed category=chat")
        }
    }

    /// Gives a session without a binding a conversation and a binding under the current sign-in,
    /// and records that sign-in on a binding written without one. When the server names another
    /// agent than a binding does, the binding and its conversation both change, so the two still
    /// agree on the agent. A binding whose conversation this device does not hold is left alone:
    /// the conversation may still be on its way from iCloud, and making another would give the
    /// session two.
    func bindUnboundSessions(
        in sessions: [KagentSessionSummary],
        live: Set<String>,
        bindings: [ConversationAgentBinding],
        conversationsByID: inout [UUID: Conversation],
        signInID currentSignInID: String?
    ) async throws -> Bool {
        var bindingsBySessionID: [String: ConversationAgentBinding] = [:]
        for binding in bindings {
            guard let sessionID = binding.sessionID else { continue }
            bindingsBySessionID[sessionID] = binding
        }
        var didChange = false
        for session in sessions where live.contains(session.id) {
            let agentID = session.agentID ?? bindingsBySessionID[session.id]?.agentID
            guard let agentID, !agentID.isEmpty else { continue }
            if let binding = bindingsBySessionID[session.id] {
                let isHeld = conversationsByID[binding.conversationId] != nil
                let namesAnotherAgent = binding.agentID != agentID
                let namesNoSignIn = currentSignInID != nil && binding.signInID == nil && isHeld
                if namesAnotherAgent, var held = conversationsByID[binding.conversationId] {
                    // The conversation's model id is what opens the chat, so it names the server's
                    // agent too, as the backup expects the two to agree.
                    held.modelId = Conversation.agentModelID(for: agentID)
                    let saved = try await conversationRepository.save(held)
                    SpotlightManager.index(saved)
                    conversationsByID[saved.id] = saved
                }
                if namesAnotherAgent || namesNoSignIn {
                    try await conversationRepository.saveAgentBinding(
                        ConversationAgentBinding(
                            conversationId: binding.conversationId, agentID: agentID,
                            sessionID: binding.sessionID, lastTaskID: binding.lastTaskID,
                            signInID: currentSignInID ?? binding.signInID
                        )
                    )
                    didChange = true
                }
                continue
            }
            let saved = try await conversationRepository.save(
                Conversation(
                    title: session.name,
                    modelId: Conversation.agentModelID(for: agentID),
                    updatedAt: session.updatedAt ?? Date()
                )
            )
            SpotlightManager.index(saved)
            try await conversationRepository.saveAgentBinding(
                ConversationAgentBinding(
                    conversationId: saved.id, agentID: agentID, sessionID: session.id, signInID: currentSignInID
                )
            )
            conversationsByID[saved.id] = saved
            didChange = true
        }
        return didChange
    }

    /// A session the server no longer holds takes its conversation with it, but only when the
    /// binding names the sign-in this device is under. Under another account or server every chat
    /// of the previous one would read as deleted.
    func removeConversationsOfDeletedSessions(
        bindings: [ConversationAgentBinding],
        live: Set<String>,
        conversationsByID: [UUID: Conversation],
        signInID currentSignInID: String?
    ) async throws -> Bool {
        guard let currentSignInID else { return false }
        var didChange = false
        for binding in bindings where binding.signInID == currentSignInID {
            guard let sessionID = binding.sessionID, !live.contains(sessionID),
                  conversationsByID[binding.conversationId] != nil else { continue }
            try await conversationRepository.delete(binding.conversationId)
            SpotlightManager.deindex(id: binding.conversationId)
            didChange = true
        }
        return didChange
    }

    /// One conversation per session. Two devices, or a first turn that made its session while a
    /// reconcile ran, can each give a session a conversation. The one with the most messages stays
    /// and the others go, as a session the server deleted would; a chat open on one that goes is
    /// moved to the one that stays.
    func keepOneConversationPerSession(
        bindings: [ConversationAgentBinding],
        live: Set<String>,
        conversationsByID: [UUID: Conversation]
    ) async throws -> Bool {
        var candidatesBySessionID: [String: [ConversationAgentBinding]] = [:]
        for binding in bindings {
            guard let sessionID = binding.sessionID, live.contains(sessionID),
                  conversationsByID[binding.conversationId] != nil else { continue }
            candidatesBySessionID[sessionID, default: []].append(binding)
        }
        var didChange = false
        for candidates in candidatesBySessionID.values where candidates.count > 1 {
            let kept = candidates.max { lhs, rhs in
                let left = conversationsByID[lhs.conversationId]?.messages.count ?? 0
                let right = conversationsByID[rhs.conversationId]?.messages.count ?? 0
                return left == right ? lhs.updatedAt < rhs.updatedAt : left < right
            }
            guard let kept, let keptConversation = conversationsByID[kept.conversationId] else { continue }
            for binding in candidates where binding.conversationId != kept.conversationId {
                moveOpenChats(from: binding.conversationId, to: keptConversation)
                try await conversationRepository.delete(binding.conversationId)
                SpotlightManager.deindex(id: binding.conversationId)
                didChange = true
            }
        }
        return didChange
    }

    /// Puts every open chat on the conversation its session is bound to, which another device may
    /// have kept in place of the one the chat wrote.
    func settleOpenChats(on bindings: [ConversationAgentBinding]) async {
        let conversations = (try? await conversationRepository.loadLocal()) ?? []
        let conversationsByID = Dictionary(conversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for chat in openChats {
            guard let sessionID = chat.session?.id,
                  let binding = bindings.first(where: { $0.sessionID == sessionID }),
                  let conversation = conversationsByID[binding.conversationId] else { continue }
            chat.adoptMirroredConversation(conversation)
        }
    }

    /// Moves the chats open on a conversation that is about to go to the one kept for its session.
    func moveOpenChats(from conversationID: UUID, to kept: Conversation) {
        for chat in openChats where chat.conversationID == conversationID {
            chat.adoptMirroredConversation(kept)
        }
    }
}

// MARK: - Chats and the stream cap

private extension KagentAgentsTabViewModel {
    /// Lets the tab know when a chat starts streaming, so the stream cap can close the oldest,
    /// and when its session or conversation changes, so the tab keeps it under the right one.
    func noteChatRegistered(_ chat: KagentChatViewModel) {
        chat.onTurnBeganStreaming = { [weak self, weak chat] in
            guard let self, let chat else { return }
            self.noteChatStartedStreaming(chat)
        }
        chat.onTargetChanged = { [weak self, weak chat] in
            guard let self, let chat else { return }
            self.noteChatTargetChanged(chat)
        }
    }

    /// Keeps the chat under its session and its conversation once either changes: a new chat that
    /// got its session leaves the agent's unsaved chat, and a chat that starts over leaves its old
    /// session's.
    func noteChatTargetChanged(_ chat: KagentChatViewModel) {
        chats = chats.filter { $0.value !== chat }
        if chat.session != nil {
            newChats = newChats.filter { $0.value !== chat }
        }
        if let sessionID = chat.session?.id { chats[sessionID] = chat }
        chatsByConversation = chatsByConversation.filter { $0.value !== chat }
        chatsByConversation[chat.conversationID] = chat
    }

    func noteChatStartedStreaming(_ chat: KagentChatViewModel) {
        // A stream that ended on its own leaves the list with the next count, so it never has a
        // live one closed in its place.
        streamingChats.removeAll { $0.chat === chat || !$0.chat.isTurnActive }
        streamingChats.append((chat: chat, startedAt: Date()))
        while streamingChats.count > Self.maximumStreamingChats {
            // Closing the stream leaves the agent's run going: the chat's state comes from the
            // server's answer, and the chat catches up when it is next in front.
            let oldest = streamingChats.removeFirst()
            oldest.chat.yieldTurnStream()
        }
    }
}

//
//  A2AOpenChatsViewModel+History.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
// MARK: - Removed agent
/// The data access of an agent the store no longer holds a card for, which nothing can be built
/// from: every call fails as one the agent does not support, so a chat still open on it says the
/// agent could not be reached. The owner drops such a chat's live state when the agent is
/// removed, so nothing is asked of this in practice.
nonisolated struct RemovedAgentRepository: A2ARepository {
    private static let failure = A2AError.unsupportedOperation
    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult {
        throw Self.failure
    }
    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        throw Self.failure
    }
    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        throw Self.failure
    }
    func subscribeToTask(id: String) async throws -> A2ATurnStream {
        throw Self.failure
    }
    func getTask(id: String, historyLength: Int?) async throws -> A2ATask {
        throw Self.failure
    }
    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        throw Self.failure
    }
    @discardableResult
    func cancelTask(id: String) async throws -> A2ATask {
        throw Self.failure
    }
}

// MARK: - History reconciliation

extension A2AOpenChatsViewModel {
    /// The session each bound conversation names, by conversation id.
    nonisolated static func sessionIDsByConversation(
        _ bindings: [ConversationAgentBinding]
    ) -> [UUID: String] {
        Dictionary(
            bindings.compactMap { binding in binding.sessionID.map { (binding.conversationId, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The A2A context each bound conversation names, by conversation id: the binding's context,
    /// falling back to its session for a binding written before contexts were captured.
    nonisolated static func contextIDsByConversation(
        _ bindings: [ConversationAgentBinding]
    ) -> [UUID: String] {
        Dictionary(
            bindings.compactMap { binding in
                guard let contextID = binding.contextID ?? binding.sessionID else { return nil }
                return (binding.conversationId, contextID)
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Gives every context the agents hold a local conversation and binding, keeps one
    /// conversation per context, and removes the conversations of legacy sessions the server
    /// deleted. Runs when the root comes up and when the session changes, so a chat started on
    /// another device shows up in the drawer.
    func reconcileAgentChatHistory() {
        historyReconcileTask?.cancel()
        guard isSignedIn() else { return }
        let repositories = repositories ?? makeRepositories()
        self.repositories = repositories
        historyReconcileTask = Task { [weak self] in
            await self?.reconcileAgentChatHistoryNow(repositories: repositories)
        }
    }
    /// The contexts an agent's chats are, from the tasks its server lists: one per context, titled
    /// as the chat list titles it and dated by its newest task.
    nonisolated static func contexts(from chats: [A2AContextChat], agentID: String) -> [A2AContextSummary] {
        chats.map { chat in
            A2AContextSummary(
                id: chat.contextID, agentID: agentID, name: chat.suggestedTitle, state: .ready,
                updatedAt: chat.newestTimestamp, failureMessage: nil
            )
        }
    }

    /// Lets the owner know when a chat starts streaming, so the stream cap can close the oldest,
    /// and when its session or conversation changes, so the chat is kept under the right one.
    func noteChatRegistered(_ chat: AgentChatSession) {
        chat.onTurnBeganStreaming = { [weak self, weak chat] in
            guard let self, let chat else { return }
            self.noteChatStartedStreaming(chat)
        }
        chat.onTargetChanged = { [weak self, weak chat] in
            guard let self, let chat else { return }
            self.noteChatTargetChanged(chat)
        }
    }

}

// MARK: - Reconciliation

private extension A2AOpenChatsViewModel {
    func reconcileAgentChatHistoryNow(repositories: [AgentRepository]) async {
        // The repositories and the sign-in are read before the first wait: a session that begins
        // while the servers are asked would have the previous account's contexts and bindings
        // recorded under the new sign-in, which a later reconcile then reads as deletions.
        let currentSignInID = signInID()
        func isStale() -> Bool {
            // The agents the set was built for are what identifies it. The client's repository is
            // a struct, so boxing one as an object makes a new box each time and would read every
            // set as different from itself.
            let current = self.repositories?.map(\.agentID)
            let asked = repositories.map(\.agentID)
            return Task.isCancelled || current != asked
                || signInID() != currentSignInID
        }
        do {
            // An agent that cannot be asked says nothing about its contexts; the others are
            // still reconciled.
            var sessions: [A2AContextSummary] = []
            var answeredAgentIDs: Set<String> = []
            for agentRepository in repositories {
                // An agent that cannot be asked says nothing about its contexts; the others are
                // still reconciled. Its failure is logged, since an agent that is down or signed
                // out otherwise leaves a user with chats that never appear and nothing to go on.
                let chats: [A2AContextChat]
                do {
                    chats = try await A2AChatListUseCase(repository: agentRepository.repository).execute()
                } catch {
                    LogManager.error("Agent chat history reconciliation skipped an agent agentID=\(agentRepository.agentID)")
                    continue
                }
                answeredAgentIDs.insert(agentRepository.agentID)
                sessions += Self.contexts(from: chats, agentID: agentRepository.agentID)
            }
            guard !isStale() else { return }
            let bindings = try await conversationRepository.loadAgentBindings()
            let conversations = try await conversationRepository.loadLocal()
            guard !isStale() else { return }
            var conversationsByID = Dictionary(
                conversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
            )
            boundSessionIDs = Self.sessionIDsByConversation(bindings)
            boundContextIDs = Self.contextIDsByConversation(bindings)
            let liveSessionIDs = Set(sessions.filter { $0.state != .deleted }.map(\.id))
            let bound = try await bindUnboundSessions(
                in: sessions, live: liveSessionIDs, bindings: bindings,
                conversationsByID: &conversationsByID, signInID: currentSignInID
            )
            guard !isStale() else { return }
            let removed = try await removeConversationsOfDeletedSessions(
                bindings: bindings, live: liveSessionIDs, conversationsByID: conversationsByID,
                signInID: currentSignInID, answeredAgentIDs: answeredAgentIDs
            )
            let kept = try await keepOneConversationPerSession(
                bindings: bindings, live: liveSessionIDs, conversationsByID: conversationsByID
            )
            if bound || removed || kept {
                // What the passes left is what a conversation's chat is found through.
                let remaining = try await conversationRepository.loadAgentBindings()
                boundSessionIDs = Self.sessionIDsByConversation(remaining)
                boundContextIDs = Self.contextIDsByConversation(remaining)
                await settleOpenChats(on: remaining)
                NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
            }
        } catch {
            LogManager.error("Agent chat history reconciliation failed category=chat")
        }
    }

    /// Gives a context without a binding a conversation and a binding under the current
    /// sign-in, and records that sign-in on a binding written without one. When the server names
    /// another agent than a binding does, the binding and its conversation both change, so the
    /// two still agree on the agent. A binding whose conversation this device does not hold is
    /// left alone: the conversation may still be on its way from iCloud, and making another
    /// would give the context two. A binding is found by its context, or by the session a
    /// binding written before contexts were captured names.
    func bindUnboundSessions(
        in sessions: [A2AContextSummary],
        live: Set<String>,
        bindings: [ConversationAgentBinding],
        conversationsByID: inout [UUID: Conversation],
        signInID currentSignInID: String?
    ) async throws -> Bool {
        var bindingsBySessionID: [String: ConversationAgentBinding] = [:]
        for binding in bindings {
            guard let sessionID = Self.contextKey(of: binding) else { continue }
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
                            sessionID: binding.sessionID, contextID: binding.contextID,
                            lastTaskID: binding.lastTaskID, cardURL: binding.cardURL,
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
                    conversationId: saved.id, agentID: agentID, contextID: session.id, signInID: currentSignInID
                )
            )
            conversationsByID[saved.id] = saved
            didChange = true
        }
        return didChange
    }

    /// A session the server no longer holds takes its conversation with it, but only when the
    /// binding names the sign-in this device is under. Under another account or server every chat
    /// of the previous one would read as deleted. An agent that could not be asked holds its
    /// sessions still as far as this device knows, so a conversation bound by one of those stays.
    func removeConversationsOfDeletedSessions(
        bindings: [ConversationAgentBinding],
        live: Set<String>,
        conversationsByID: [UUID: Conversation],
        signInID currentSignInID: String?,
        answeredAgentIDs: Set<String>
    ) async throws -> Bool {
        guard let currentSignInID else { return false }
        var didChange = false
        for binding in bindings where binding.signInID == currentSignInID {
            guard answeredAgentIDs.contains(binding.agentID) else { continue }
            guard let sessionID = binding.sessionID, !live.contains(sessionID),
                  conversationsByID[binding.conversationId] != nil else { continue }
            try await conversationRepository.delete(binding.conversationId)
            SpotlightManager.deindex(id: binding.conversationId)
            didChange = true
        }
        return didChange
    }

    /// One conversation per context. Two devices, or a first turn that made its context while a
    /// reconcile ran, can each give a context a conversation. The one with the most messages stays
    /// and the others go, as a session the server deleted would; a chat open on one that goes is
    /// moved to the one that stays.
    func keepOneConversationPerSession(
        bindings: [ConversationAgentBinding],
        live: Set<String>,
        conversationsByID: [UUID: Conversation]
    ) async throws -> Bool {
        var candidatesBySessionID: [String: [ConversationAgentBinding]] = [:]
        for binding in bindings {
            guard let sessionID = Self.contextKey(of: binding), live.contains(sessionID),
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
                  let binding = bindings.first(where: { Self.contextKey(of: $0) == sessionID }),
                  let conversation = conversationsByID[binding.conversationId] else { continue }
            chat.adoptMirroredConversation(conversation)
        }
    }
    /// The context a binding names: the context itself, or the session of a binding written
    /// before contexts were captured.
    nonisolated static func contextKey(of binding: ConversationAgentBinding) -> String? {
        binding.contextID ?? binding.sessionID
    }

    /// Moves the chats open on a conversation that is about to go to the one kept for its session.
    func moveOpenChats(from conversationID: UUID, to kept: Conversation) {
        for chat in openChats where chat.conversationID == conversationID {
            chat.adoptMirroredConversation(kept)
        }
    }
}

// MARK: - Chats and the stream cap

private extension A2AOpenChatsViewModel {
    /// Keeps the chat under the conversation it is on now, and under no other: a chat that adopts
    /// the conversation bound to its session, or one the reconcile keeps for its session, leaves
    /// the key of the conversation it was opened on.
    func noteChatTargetChanged(_ chat: AgentChatSession) {
        chats = chats.filter { $0.value !== chat }
        chats[chat.conversationID] = chat
        // A context has one chat: the chat leaves the context it is no longer on, and a chat
        // that now names a context is the one its context is found by.
        contextChats = contextChats.filter { $0.value !== chat }
        if let contextID = chat.session?.id {
            contextChats[contextID] = chat
        }
        // A chat that moved onto a target leaves any other chat on the same target behind: it
        // gives up its stream here, so one context does not stream through two chats at once.
        let superseded = openChats.filter { other in
            other !== chat
                && (other.conversationID == chat.conversationID
                    || (chat.session?.id != nil && other.session?.id == chat.session?.id)
                    || (chat.agentContextID != nil && other.agentContextID == chat.agentContextID))
        }
        guard !superseded.isEmpty else { return }
        for other in superseded {
            other.yieldTurnStream()
        }
        let supersededIDs = Set(superseded.map { ObjectIdentifier($0) })
        chats = chats.filter { !supersededIDs.contains(ObjectIdentifier($0.value)) }
        contextChats = contextChats.filter { !supersededIDs.contains(ObjectIdentifier($0.value)) }
    }

    func noteChatStartedStreaming(_ chat: AgentChatSession) {
        // A stream that ended on its own leaves the list with the next count, so it is never
        // counted again and never has a live one closed in its place.
        streamingChats.removeAll { $0.chat === chat || !$0.chat.isTurnActive }
        streamingChats.append((chat: chat, startedAt: Date()))
        while streamingChats.count > Self.maximumStreamingChats {
            // The chat on screen keeps its stream even when it is the oldest; the oldest hidden
            // stream yields. Closing the stream leaves the agent's run going: the chat's state
            // comes from the server's answer, and the chat catches up when it is next in front.
            guard let oldest = streamingChats.first(where: { $0.chat !== visibleChat }) else { break }
            streamingChats.removeAll { $0.chat === oldest.chat }
            oldest.chat.yieldTurnStream()
        }
    }
}

//
//  KagentOpenChatsViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The agent chats that are open, wherever the app shows them.
///
/// One `KagentChatViewModel` is kept per agent conversation for as long as the kagent session lasts:
/// leaving a chat closes nothing, a turn keeps streaming, and the conversation's chat is the same one
/// when the user returns to it from the drawer. The scene, sign-out and connectivity events every
/// open chat needs arrive here, because a chat that is off screen hears none of them itself. The
/// kagent sessions are also reconciled into local conversations from here, so a session started
/// elsewhere shows up in recents.
@Observable
@MainActor
final class KagentOpenChatsViewModel {
    // MARK: - Types

    enum Event {
        /// The app's root came up: the kagent sessions are reconciled into local conversations.
        case viewAppeared
        /// The kagent session began or ended, so the open chats and the client they came from are stale.
        case sessionChanged
        /// The app came back to the foreground, which every open chat hears, on screen or not.
        case sceneBecameActive
        /// The app left the foreground.
        case sceneEnteredBackground
        /// The Mac woke from sleep, or a satisfied network path moved to other interfaces. No
        /// scene event follows either, yet the streams the chats kept may have died with them.
        case connectionMayHaveDropped
    }

    typealias IsSignedIn = @MainActor @Sendable () -> Bool
    typealias MakeRepository = @MainActor () -> any KagentRepository
    typealias MakeChat = @MainActor (KagentAgentSummary, KagentSessionSummary?, Conversation) -> KagentChatViewModel

    // MARK: - Properties

    private let makeRepository: MakeRepository
    /// Built for the server configured when the session began; a new session builds a new one.
    private var repository: (any KagentRepository)?
    private let isSignedIn: IsSignedIn
    private let makeChat: MakeChat
    /// Each agent conversation's chat, by the conversation's id. A view asks for one while it
    /// renders, so creating it is not a change anything observes.
    @ObservationIgnored private var chats: [UUID: KagentChatViewModel] = [:]
    /// Writes the transcript of an agent chat into the local conversation store, so recents,
    /// search, and offline reading have it.
    private let conversationRepository: ConversationRepositoryProtocol
    /// Coalesces the reconciliation of the server's sessions into local conversations.
    private var historyReconcileTask: Task<Void, Never>?
    /// The chats streaming right now, oldest first, which the stream cap enforces against.
    @ObservationIgnored private var streamingChats: [(chat: KagentChatViewModel, startedAt: Date)] = []

    /// How many chats may stream at once across the app. When the cap is reached, the oldest
    /// stream is closed without stopping its run: its state then comes from the server's answer,
    /// and reopening the session attaches again.
    nonisolated static let maximumStreamingChats = 3

    /// The system's wake and path changes, which move no scene phase the chats could catch the
    /// dropped streams through.
    private let connectivity: any KagentConnectivityMonitoring
    private var connectivityTask: Task<Void, Never>?

    // MARK: - Init

    /// - parameter makeRepository: Builds the repository of the session at hand. It is called
    ///   again after `sessionChanged`, because a repository is bound to the server it was built for.
    /// - parameter makeChat: Builds an agent conversation's chat the first time it opens, for the
    ///   server of the session at hand.
    /// - parameter connectivity: The wake and network-path events no scene change announces.
    init(
        makeRepository: @escaping MakeRepository = ConnectKagentRepository.liveOrUnconfigured,
        makeChat: @escaping MakeChat = { agent, session, conversation in
            KagentChatViewModel(agent: agent, session: session, conversation: conversation)
        },
        isSignedIn: @escaping IsSignedIn = { KagentAuthManager.shared.isSignedIn },
        conversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        connectivity: any KagentConnectivityMonitoring = KagentConnectivityManager()
    ) {
        self.makeRepository = makeRepository
        self.makeChat = makeChat
        self.isSignedIn = isSignedIn
        self.conversationRepository = conversationRepository
        self.connectivity = connectivity
        let events = connectivity.events
        connectivityTask = Task { [weak self] in
            for await _ in events {
                self?.send(.connectionMayHaveDropped)
            }
        }
        connectivity.start()
    }

    isolated deinit {
        connectivityTask?.cancel()
        connectivity.stop()
        historyReconcileTask?.cancel()
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            reconcileAgentChatHistory()
        case .sessionChanged:
            // Nothing of the previous session stays: not its chats, and not the client that would
            // go on asking the server it was built for.
            repository = nil
            // A chat streaming off screen would hold its stream open after it is dropped.
            openChats.forEach { $0.send(.signedOut) }
            chats = [:]
            streamingChats = []
            reconcileAgentChatHistory()
        case .sceneBecameActive:
            openChats.forEach { $0.send(.sceneBecameActive) }
        case .sceneEnteredBackground:
            openChats.forEach { $0.send(.sceneEnteredBackground) }
        case .connectionMayHaveDropped:
            // A sleep or a handoff the scene never reported: the streams the chats kept are not
            // to be trusted, so every open chat catches up as it would on the scene's return.
            openChats.forEach { $0.send(.connectionMayHaveDropped) }
        }
    }

    var openChats: [KagentChatViewModel] {
        Array(chats.values)
    }

    /// The chat of an agent conversation: the one opened before, or a new one for it.
    func chat(for conversation: Conversation, agent: KagentAgentSummary) -> KagentChatViewModel {
        if let chat = chats[conversation.id] { return chat }
        let chat = makeChat(agent, nil, conversation)
        chats[conversation.id] = chat
        noteChatRegistered(chat)
        return chat
    }

    /// What is running or waiting in one of the open chats: `nil` when no open chat holds that
    /// session. An open chat counts before any read of the server can say it, so a turn started on
    /// this device shows up in recents at once.
    func activity(agentID: String, session sessionID: String) -> KagentActiveSession? {
        guard let chat = openChats.first(where: { $0.agent.id == agentID && $0.session?.id == sessionID }) else {
            return nil
        }
        if chat.isTurnActive {
            let taskIDs = chat.taskID.map { [$0] } ?? []
            return KagentActiveSession(sessionID: sessionID, state: .working, taskIDs: taskIDs)
        }
        if chat.isWaitingForAnswer {
            return KagentActiveSession(sessionID: sessionID, state: .inputRequired)
        }
        return nil
    }

    /// Waits until the reconciliation of the server's sessions into local conversations, if one
    /// is in flight, has settled.
    func settleHistoryReconciliation() async {
        await historyReconcileTask?.value
    }
}

// MARK: - Private

private extension KagentOpenChatsViewModel {
    /// Gives every session the server holds a local conversation and binding, and drops the
    /// conversations of sessions the server no longer holds. Runs on launch, on refresh, and when
    /// the session changes, so a session started in the kagent UI or on another device shows up
    /// in recents.
    func reconcileAgentChatHistory() {
        historyReconcileTask?.cancel()
        guard isSignedIn() else { return }
        let repository = repository ?? makeRepository()
        self.repository = repository
        historyReconcileTask = Task { [weak self] in
            await self?.reconcileAgentChatHistoryNow(repository: repository)
        }
    }

    func reconcileAgentChatHistoryNow(repository: any KagentRepository) async {
        do {
            let sessions = try await repository.listSessions(agentID: nil)
            guard !Task.isCancelled else { return }
            let bindings = try await conversationRepository.loadAgentBindings()
            let conversations = try await conversationRepository.loadLocal()
            var bindingsBySessionID: [String: ConversationAgentBinding] = [:]
            for binding in bindings {
                guard let sessionID = binding.sessionID else { continue }
                bindingsBySessionID[sessionID] = binding
            }
            let conversationsByID = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0) })
            var didChange = false
            var liveSessionIDs = Set<String>()
            for session in sessions where session.state != .deleted {
                liveSessionIDs.insert(session.id)
                let agentID = session.agentID ?? bindingsBySessionID[session.id]?.agentID
                guard let agentID, !agentID.isEmpty else { continue }
                if try await file(session, with: agentID, boundBy: bindingsBySessionID[session.id]) {
                    didChange = true
                }
            }
            if try await dropConversationsOfEndedSessions(
                boundBy: bindings, live: liveSessionIDs, known: Set(conversationsByID.keys)
            ) {
                didChange = true
            }
            if didChange {
                NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
            }
        } catch {
            LogManager.error("Kagent chat history reconciliation failed category=chat")
        }
    }

    /// Deletes the local conversation of every binding whose session the server no longer holds.
    /// Whether anything was deleted is returned.
    func dropConversationsOfEndedSessions(
        boundBy bindings: [ConversationAgentBinding], live sessionIDs: Set<String>, known conversationIDs: Set<UUID>
    ) async throws -> Bool {
        let ended = bindings.filter { binding in
            guard let sessionID = binding.sessionID, !sessionIDs.contains(sessionID) else { return false }
            return conversationIDs.contains(binding.conversationId)
        }
        for binding in ended {
            try await conversationRepository.delete(binding.conversationId)
        }
        return !ended.isEmpty
    }

    /// Gives one server session its local conversation and binding, when it has none or its agent
    /// changed. Whether anything was written is returned.
    func file(_ session: KagentSessionSummary, with agentID: String,
              boundBy binding: ConversationAgentBinding?) async throws -> Bool {
        if let binding {
            guard binding.agentID != agentID else { return false }
            try await conversationRepository.saveAgentBinding(
                ConversationAgentBinding(
                    conversationId: binding.conversationId, agentID: agentID,
                    sessionID: binding.sessionID, lastTaskID: binding.lastTaskID
                )
            )
            return true
        }
        let conversation = Conversation(
            title: session.name,
            modelId: Conversation.agentModelID(for: agentID),
            updatedAt: session.updatedAt ?? Date()
        )
        let saved = try await conversationRepository.save(conversation)
        try await conversationRepository.saveAgentBinding(
            ConversationAgentBinding(
                conversationId: saved.id, agentID: agentID, sessionID: session.id
            )
        )
        return true
    }

    /// Lets the owner know when a chat starts streaming, so the stream cap can close the oldest.
    func noteChatRegistered(_ chat: KagentChatViewModel) {
        chat.onTurnBeganStreaming = { [weak self, weak chat] in
            guard let self, let chat else { return }
            self.noteChatStartedStreaming(chat)
        }
    }

    func noteChatStartedStreaming(_ chat: KagentChatViewModel) {
        streamingChats.removeAll { $0.chat === chat }
        streamingChats.append((chat: chat, startedAt: Date()))
        while streamingChats.count > Self.maximumStreamingChats {
            // Closing the stream leaves the agent's run going: the chat's state comes from the
            // server's answer, and reopening the session attaches again.
            let oldest = streamingChats.removeFirst()
            oldest.chat.closeTurnStream()
        }
    }
}

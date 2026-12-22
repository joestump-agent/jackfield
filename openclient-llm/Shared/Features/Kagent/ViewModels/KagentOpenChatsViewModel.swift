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
/// One agent chat is kept per agent conversation for as long as the kagent session lasts:
/// leaving a chat closes nothing, a turn keeps streaming, and the conversation's chat is the same one
/// when the user returns to it from the drawer. The scene, sign-out and connectivity events every
/// open chat needs arrive here, because a chat that is off screen hears none of them itself. The
/// kagent sessions are also reconciled into local conversations from here, so a session started
/// elsewhere shows up in recents. The chats, the session each conversation is bound to and the
/// stream cap are kept in `KagentOpenChatsViewModel+History`.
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
    typealias SignInID = @MainActor @Sendable () -> String?
    typealias MakeRepository = @MainActor () -> any KagentRepository
    typealias MakeChat = @MainActor (KagentAgentSummary, KagentSessionSummary?, Conversation) -> KagentChatSession

    // MARK: - Properties

    let makeRepository: MakeRepository
    /// Built for the server configured when the session began; a new session builds a new one.
    var repository: (any KagentRepository)?
    private let makeChat: MakeChat
    /// Each open chat, by the id of the conversation it is on. A view asks for one while it
    /// renders, so creating it is not a change anything observes.
    @ObservationIgnored var chats: [UUID: KagentChatSession] = [:]
    /// The session each bound conversation names, by conversation id, as the last reconciliation
    /// of the server's sessions read it.
    @ObservationIgnored var boundSessionIDs: [UUID: String] = [:]
    let isSignedIn: IsSignedIn
    /// The sign-in the device is under, which the reconciliation scopes its writes to.
    let signInID: SignInID
    /// Writes the transcript of an agent chat into the local conversation store, so recents,
    /// search, and offline reading have it.
    let conversationRepository: ConversationRepositoryProtocol
    /// Coalesces the reconciliation of the server's sessions into local conversations.
    var historyReconcileTask: Task<Void, Never>?
    /// The chats streaming right now, oldest first, which the stream cap enforces against.
    @ObservationIgnored var streamingChats: [(chat: KagentChatSession, startedAt: Date)] = []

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
    /// - parameter signInID: The sign-in the device is under, which the bindings the reconcile
    ///   records are scoped to.
    /// - parameter connectivity: The wake and network-path events no scene change announces.
    init(
        makeRepository: @escaping MakeRepository = ConnectKagentRepository.liveOrUnconfigured,
        makeChat: @escaping MakeChat = { agent, session, conversation in
            let engine = A2ATurnEngine(agentID: agent.id, session: session, conversation: conversation)
            return KagentChatSession(
                ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
            )
        },
        isSignedIn: @escaping IsSignedIn = { KagentAuthManager.shared.isSignedIn },
        signInID: @escaping SignInID = { KagentAuthManager.shared.signInID },
        conversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        connectivity: any KagentConnectivityMonitoring = KagentConnectivityManager()
    ) {
        self.makeRepository = makeRepository
        self.makeChat = makeChat
        self.isSignedIn = isSignedIn
        self.signInID = signInID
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
            // Nothing of the previous session stays: not its chats, not the sessions its
            // bindings named, not a reconciliation still in flight, and not the client that would
            // go on asking the server it was built for.
            historyReconcileTask?.cancel()
            repository = nil
            // A chat streaming off screen would hold its stream open after it is dropped.
            openChats.forEach { $0.send(.signedOut) }
            chats = [:]
            boundSessionIDs = [:]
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

    var openChats: [KagentChatSession] {
        Array(chats.values)
    }

    /// The chat of an agent conversation: the one opened before, the one already open on the
    /// session the conversation is bound to, or a new one for it. A session has one chat, so a
    /// second conversation bound to the same session, which the reconciliation removes, opens the
    /// chat that is already open.
    func chat(for conversation: Conversation, agent: KagentAgentSummary) -> KagentChatSession {
        if let chat = chats[conversation.id] { return chat }
        if let sessionID = boundSessionIDs[conversation.id],
           let chat = openChats.first(where: { $0.session?.id == sessionID }) {
            return chat
        }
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

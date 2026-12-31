//
//  A2AOpenChatsViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The agent chats that are open, wherever the app shows them.
///
/// One agent chat is kept per agent conversation for as long as the A2A context lasts:
/// leaving a chat closes nothing, a turn keeps streaming, and the conversation's chat is the same one
/// when the user returns to it from the drawer. The scene, sign-out and connectivity events every
/// open chat needs arrive here, because a chat that is off screen hears none of them itself. The
/// A2A contexts are also reconciled into local conversations from here, so a session started
/// elsewhere shows up in recents. The chats, the session each conversation is bound to and the
/// stream cap are kept in `A2AOpenChatsViewModel+History`.
@Observable
@MainActor
final class A2AOpenChatsViewModel {
    // MARK: - Types

    enum Event {
        /// The app's root came up: the A2A contexts are reconciled into local conversations.
        case viewAppeared
        /// The A2A context began or ended, so the open chats and the client they came from are stale.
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
    /// One saved agent's A2A data access: an agent's contexts are listed through the repository
    /// its card builds, and the conversations they are bound to name the agent by its local id.
    struct AgentRepository {
        let agentID: String
        let repository: any A2ARepository
        /// The repositories of every agent the store holds, built the way every agent chat's is.
        @MainActor
        static func saved() -> [AgentRepository] {
            let store = A2AAgentStore.shared
            return store.listAgents().map { AgentRepository(agentID: $0.id, repository: store.repository(for: $0)) }
        }
    }
    typealias MakeRepositories = @MainActor () -> [AgentRepository]
    typealias MakeChat = @MainActor (A2AAgentSummary, A2AContextSummary?, Conversation) -> AgentChatSession

    // MARK: - Properties

    let makeRepositories: MakeRepositories
    /// Built for the agents and the sign-ins configured when the session began; a new session
    /// builds new ones.
    var repositories: [AgentRepository]?
    private let makeChat: MakeChat
    /// Each open chat, by the id of the conversation it is on. A view asks for one while it
    /// renders, so creating it is not a change anything observes. A chat on a context also lives
    /// in `contextChats`, by that context's id; a chat with no context yet, the unsaved new chat
    /// an agent keeps until its first message names one, lives here alone.
    @ObservationIgnored var chats: [UUID: AgentChatSession] = [:]
    /// Each context's chat, by the A2A context id. A context has one chat: a second conversation
    /// that opens the same context finds the chat already open. An unsaved new chat has no
    /// context and is not kept here.
    @ObservationIgnored var contextChats: [String: AgentChatSession] = [:]
    /// The session each bound conversation names, by conversation id, as the last reconciliation
    /// of the server's sessions read it.
    @ObservationIgnored var boundSessionIDs: [UUID: String] = [:]
    /// The A2A context each bound conversation names, by conversation id: the binding's context,
    /// falling back to its session for a binding written before contexts were captured.
    @ObservationIgnored var boundContextIDs: [UUID: String] = [:]
    /// The chat on screen, which the stream cap never closes. A chat that is neither this one nor
    /// streaming is released when another becomes visible.
    @ObservationIgnored weak var visibleChat: AgentChatSession?
    let isSignedIn: IsSignedIn
    /// Reads the saved agents and their sign-ins again when the app comes back, before the open
    /// chats are asked anything.
    private let refreshAgents: @MainActor () -> Void
    /// The sign-in the device is under, which the reconciliation scopes its writes to.
    let signInID: SignInID
    /// Writes the transcript of an agent chat into the local conversation store, so recents,
    /// search, and offline reading have it.
    let conversationRepository: ConversationRepositoryProtocol
    /// Coalesces the reconciliation of the server's sessions into local conversations.
    var historyReconcileTask: Task<Void, Never>?
    /// The chats streaming right now, oldest first, which the stream cap enforces against.
    @ObservationIgnored var streamingChats: [(chat: AgentChatSession, startedAt: Date)] = []

    /// How many chats may stream at once across the app. When the cap is reached, the oldest
    /// stream is closed without stopping its run: its state then comes from the server's answer,
    /// and reopening the session attaches again.
    nonisolated static let maximumStreamingChats = 3

    /// The system's wake and path changes, which move no scene phase the chats could catch the
    /// dropped streams through.
    private let connectivity: any A2AConnectivityMonitoring
    private var connectivityTask: Task<Void, Never>?

    // MARK: - Init

    /// - parameter makeRepositories: Builds each saved agent's repository for the session at
    ///   hand. They are built again after `sessionChanged`, because a repository is bound to the
    ///   sign-in it was built for.
    /// - parameter makeChat: Builds an agent conversation's chat the first time it opens, for the
    ///   server of the session at hand.
    /// - parameter signInID: The sign-in the device is under, which the bindings the reconcile
    ///   records are scoped to.
    /// - parameter connectivity: The wake and network-path events no scene change announces.
    init(
        makeRepositories: @escaping MakeRepositories = {
            AgentRepository.saved()
        },
        makeChat: @escaping MakeChat = { agent, session, conversation in
            let store = A2AAgentStore.shared
            let record = store.listAgents().record(named: agent.id)
            let engine = A2ATurnEngine(
                agent: agent, session: session, conversation: conversation,
                a2aRepository: record.map { store.repository(for: $0) } ?? RemovedAgentRepository(),
                isSignedIn: { record.map { store.isSignedIn($0) } ?? false }
            )
            return AgentChatSession(
                ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
            )
        },
        isSignedIn: @escaping IsSignedIn = { true },
        refreshAgents: @escaping @MainActor () -> Void = { A2AAgentStore.shared.refreshAgents() },
        signInID: @escaping SignInID = { nil },
        conversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        connectivity: any A2AConnectivityMonitoring = A2AConnectivityManager()
    ) {
        self.makeRepositories = makeRepositories
        self.makeChat = makeChat
        self.isSignedIn = isSignedIn
        self.refreshAgents = refreshAgents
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
            // Nothing of the previous session stays: not its chats, not the contexts its
            // bindings named, not a reconciliation still in flight, and not the clients that
            // would go on asking the servers they were built for.
            historyReconcileTask?.cancel()
            repositories = nil
            // A chat streaming off screen would hold its stream open after it is dropped.
            openChats.forEach { $0.send(.signedOut) }
            chats = [:]
            contextChats = [:]
            boundSessionIDs = [:]
            boundContextIDs = [:]
            visibleChat = nil
            streamingChats = []
            reconcileAgentChatHistory()
        case .sceneBecameActive:
            refreshAgents()
            openChats.forEach { $0.send(.sceneBecameActive) }
        case .sceneEnteredBackground:
            openChats.forEach { $0.send(.sceneEnteredBackground) }
            // The chats off screen and idle end here; streaming chats go on in the background.
            releaseHiddenChats()
        case .connectionMayHaveDropped:
            // A sleep or a handoff the scene never reported: the streams the chats kept are not
            // to be trusted, so every open chat catches up as it would on the scene's return.
            openChats.forEach { $0.send(.connectionMayHaveDropped) }
        }
    }

    var openChats: [AgentChatSession] {
        Array(chats.values)
    }

    /// The chat of an agent conversation: the one opened before, the chat already open on the
    /// context it is bound to, or a new one for it. A context has one chat, so a second
    /// conversation bound to the same session, which the reconciliation removes, opens the chat
    /// that is already open. A view asks while it renders, for the conversation it was given rather
    /// than the chat it shows, so asking neither changes which chat is visible nor releases one.
    func chat(for conversation: Conversation, agent: A2AAgentSummary) -> AgentChatSession {
        if let chat = chats[conversation.id] { return chat }
        // A context has one chat whichever route opens it: the chat already open on the context
        // the conversation is bound to is the one this conversation opens.
        let boundID = boundSessionIDs[conversation.id] ?? boundContextIDs[conversation.id]
        if let boundID {
            if let chat = contextChats[boundID] { return chat }
            if let chat = openChats.first(where: { $0.session?.id == boundID || $0.agentContextID == boundID }) {
                return chat
            }
        }
        let chat = makeChat(agent, nil, conversation)
        chats[conversation.id] = chat
        noteChatRegistered(chat)
        return chat
    }

    /// Takes in a chat built outside the owner, as the chat-target picker builds one, so it is
    /// kept, capped, and released like any other.
    func adopt(_ chat: AgentChatSession) {
        chats[chat.conversationID] = chat
        if let contextID = chat.session?.id {
            contextChats[contextID] = chat
        }
        noteChatRegistered(chat)
    }

    /// Marks the chat on screen as the visible one, which the stream cap never closes, and
    /// releases the chats that are neither visible nor streaming: they end with it, and
    /// reopening makes a fresh chat that catches up from the server. `nil` says that no agent chat
    /// is on screen, as when a model chat is: the cap no longer exempts one, and the chat left
    /// behind stays open until another agent chat takes the screen or the app leaves it.
    func markVisible(_ chat: AgentChatSession?) {
        visibleChat = chat
        guard chat != nil else { return }
        releaseHiddenChats()
    }

    /// A chat with text typed and not sent is kept, because nothing else holds that text.
    private func releaseHiddenChats() {
        let hidden = openChats.filter { $0 !== visibleChat && !$0.isTurnActive && $0.composerText.isEmpty }
        guard !hidden.isEmpty else { return }
        let hiddenIDs = Set(hidden.map { ObjectIdentifier($0) })
        for chat in hidden { chat.release() }
        chats = chats.filter { !hiddenIDs.contains(ObjectIdentifier($0.value)) }
        contextChats = contextChats.filter { !hiddenIDs.contains(ObjectIdentifier($0.value)) }
    }

    /// Drops the chats of one agent, because the agent is gone from the agent store: its live
    /// state is no longer this device's to keep, the way a sign-out drops a chat's session.
    /// Each dropped chat closes its stream without stopping the agent's run, so a context that an
    /// agent is later re-added under is found again by its transcript.
    func dropChats(forAgent agentID: String) {
        let dropped = openChats.filter { $0.agent.id == agentID }
        for chat in dropped {
            chat.send(.signedOut)
        }
        chats = chats.filter { $0.value.agent.id != agentID }
        contextChats = contextChats.filter { $0.value.agent.id != agentID }
        streamingChats.removeAll { $0.chat.agent.id == agentID }
    }

    /// What is running or waiting in one of the open chats: `nil` when no open chat holds that
    /// session. An open chat counts before any read of the server can say it, so a turn started on
    /// this device shows up in recents at once.
    func activity(agentID: String, session sessionID: String) -> A2AActiveContext? {
        guard let chat = openChats.first(where: { $0.agent.id == agentID && $0.session?.id == sessionID }) else {
            return nil
        }
        return activity(of: chat, sessionID: sessionID)
    }

    /// What is running or waiting in an open chat on a context, by the context id.
    func activity(agentID: String, contextID: String) -> A2AActiveContext? {
        guard let chat = contextChats[contextID], chat.agent.id == agentID else { return nil }
        return activity(of: chat, sessionID: contextID)
    }

    /// The running or waiting state a chat shows, or `nil` when it is idle.
    private func activity(of chat: AgentChatSession, sessionID: String) -> A2AActiveContext? {
        if chat.isTurnActive {
            let taskIDs = chat.taskID.map { [$0] } ?? []
            return A2AActiveContext(sessionID: sessionID, state: .working, taskIDs: taskIDs)
        }
        if chat.isWaitingForAnswer {
            return A2AActiveContext(sessionID: sessionID, state: .inputRequired)
        }
        return nil
    }

    /// Waits until the reconciliation of the server's sessions into local conversations, if one
    /// is in flight, has settled.
    func settleHistoryReconciliation() async {
        await historyReconcileTask?.value
    }
}

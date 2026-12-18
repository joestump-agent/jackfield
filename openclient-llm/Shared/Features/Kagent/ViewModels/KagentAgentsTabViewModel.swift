//
//  KagentAgentsTabViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The Agents tab: the agents the signed-in user can chat with, and the chats it opened with them.
///
/// The tab keeps one chat per session for as long as the kagent session lasts, plus one unsaved
/// new chat per agent. Going back to the list, opening another session, or leaving the tab closes
/// nothing: a turn keeps streaming, and the session's chat is the same one when the user returns
/// to it. The Mac sidebar rebuilds the tab's views each time it shows them, so the open chats are
/// kept here rather than in a view.
@Observable
@MainActor
final class KagentAgentsTabViewModel {
    // MARK: - Types

    enum State: Equatable {
        /// The first load is in flight.
        case loading
        case loaded([KagentAgentSummary])
        case empty
        /// The list could not be loaded. The message is localized and never carries a server payload.
        case failed(String)
        /// There is no signed-in kagent session to list agents for.
        case signedOut
    }

    enum Event {
        case viewAppeared
        /// The tab's views went away. Its chats keep streaming; the asking about what is running
        /// stops unless the Mac sidebar is watching, and the tab reads again when it comes back.
        case viewDisappeared
        /// The app shows a count of what is running outside the tab, as the Mac sidebar does. While
        /// it does, what is running stays fresh while the tab's own views are away.
        case sidebarWatching(Bool)
        case refreshTapped
        case retryTapped
        /// The kagent session began or ended, so the list, the client it came from, and the open
        /// chats are stale.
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
    typealias MakeChat = @MainActor (KagentAgentSummary, KagentSessionSummary?) -> KagentChatViewModel

    // MARK: - Properties

    private(set) var state: State = .loading
    /// A later load is in flight over a list that is already on screen.
    private(set) var isRefreshing = false
    /// Whether the tab asks what is running on a beat, which is how a run started on another
    /// device, the Mac, or the kagent UI shows up here.
    private(set) var isPollingActiveSessions = false
    /// The Mac sidebar shows a count of what is running, which has to stay fresh while the tab's
    /// own views are away.
    private(set) var isSidebarWatching = false
    /// What the server last said about each agent's sessions, by the agent's `namespace/name`. A
    /// read that failed leaves the previous answer, so the tab does not report a run stopped only
    /// because the server did not answer. `activity` is what the views read.
    private var activeSessions: [String: [KagentActiveSession]] = [:]
    /// The agent whose chat the tab shows over the list.
    var openAgent: KagentAgentSummary?

    /// Whether a kagent session exists. `HomeView` watches the same sign-in, which outlives this
    /// tab's views, and reports a session that begins or ends with `sessionChanged`.
    var hasSession: Bool { isSignedIn() }

    private let makeRepository: MakeRepository
    /// Built for the server configured when the session began; a new session builds a new one.
    private var repository: (any KagentRepository)?
    private let isSignedIn: IsSignedIn
    private var hasLoaded = false
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0
    private let makeChat: MakeChat
    /// Each session's chat, by the session's id. A view asks for one while it renders, so
    /// creating it is not a change anything observes.
    @ObservationIgnored private var chats: [String: KagentChatViewModel] = [:]
    /// Each agent's unsaved new chat, by the agent's `namespace/name`, kept until the first
    /// message gives it a session.
    @ObservationIgnored private var newChats: [String: KagentChatViewModel] = [:]
    /// Writes the transcript of an agent chat into the local conversation store, so recents,
    /// search, and offline reading have it.
    private let conversationRepository: ConversationRepositoryProtocol
    /// Coalesces the reconciliation of the server's sessions into local conversations.
    private var historyReconcileTask: Task<Void, Never>?
    /// The chats streaming right now, oldest first, which the stream cap enforces against.
    @ObservationIgnored private var streamingChats: [(chat: KagentChatViewModel, startedAt: Date)] = []

    /// Every chat the tab holds: each session's chat and each agent's unsaved new chat.
    private var openChats: [KagentChatViewModel] {
        Array(chats.values) + Array(newChats.values)
    }

    /// The system's wake and path changes, which move no scene phase the chats could catch the
    /// dropped streams through. Watched for as long as the tab lives, because its chats keep
    /// streaming when the scene stays exactly as it was.
    private let connectivity: any KagentConnectivityMonitoring
    private var connectivityTask: Task<Void, Never>?

    /// How long the beat waits between reads. A run started elsewhere shows up within this long.
    /// Injectable, so a test does not have to wait it out.
    nonisolated static let defaultActiveSessionsInterval: Duration = .seconds(15)
    private let activeSessionsInterval: Duration

    /// How many agents are asked at once. One ask pages through every session the caller holds
    /// with that agent, so the tab asks a few at a time rather than all of them together.
    nonisolated static let activeSessionsAgentLimit = 4

    /// How many chats may stream at once across the app. When the cap is reached, the oldest
    /// stream is closed without stopping its run: its state then comes from the server's answer,
    /// and reopening the session attaches again.
    nonisolated static let maximumStreamingChats = 3

    /// The beat that keeps the answer fresh, owned by the tab for as long as anything shows
    /// what is running and the session lasts. One read at a time is owned beside it.
    private var activeSessionsTask: Task<Void, Never>?
    private var activeSessionReadTask: Task<Void, Never>?
    /// The tab is on screen, whichever of its screens it shows. This and the Mac sidebar's
    /// watching are the two things that keep the beat going.
    private var isTabOnScreen = false
    /// The app is in the background, where nothing shows what is running.
    private var isSceneInBackground = false
    private var pollingGeneration = 0
    private var readGeneration = 0

    // MARK: - Init

    /// - parameter makeRepository: Builds the repository of the session at hand. It is called
    ///   again after `sessionChanged`, because a repository is bound to the server it was built for.
    /// - parameter makeChat: Builds an agent's chat the first time the tab opens it, for the
    ///   server of the session at hand.
    /// - parameter connectivity: The wake and network-path events no scene change announces.
    ///   The tab hands each one to every open chat, which catches up the way it does on return
    ///   from the background.
    init(
        makeRepository: @escaping MakeRepository = ConnectKagentRepository.liveOrUnconfigured,
        makeChat: @escaping MakeChat = { agent, session in KagentChatViewModel(agent: agent, session: session) },
        isSignedIn: @escaping IsSignedIn = { KagentAuthManager.shared.isSignedIn },
        activeSessionsInterval: Duration = KagentAgentsTabViewModel.defaultActiveSessionsInterval,
        conversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        connectivity: any KagentConnectivityMonitoring = KagentConnectivityManager()
    ) {
        self.makeRepository = makeRepository
        self.makeChat = makeChat
        self.isSignedIn = isSignedIn
        self.activeSessionsInterval = activeSessionsInterval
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
        loadTask?.cancel()
        activeSessionsTask?.cancel()
        activeSessionReadTask?.cancel()
        historyReconcileTask?.cancel()
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            isTabOnScreen = true
            startActiveSessionsPolling()
            guard hasLoaded else {
                load()
                return
            }
            // The list is already on screen, so only what is running has gone stale.
            refreshActiveSessions()
        case .viewDisappeared:
            isTabOnScreen = false
            // The sidebar's count still needs the beat.
            if !isSidebarWatching { stopActiveSessionsPolling() }
        case .sidebarWatching(let watching):
            setSidebarWatching(watching)
        case .refreshTapped, .retryTapped:
            load()
        case .sessionChanged:
            // Nothing of the previous session stays: not its agents, not its chats, not the answer
            // about what was running, and not the client that would go on asking the server it
            // was built for.
            repository = nil
            openAgent = nil
            // A chat streaming off screen would hold its stream open after it is dropped.
            openChats.forEach { $0.send(.signedOut) }
            chats = [:]
            newChats = [:]
            stopActiveSessionsPolling()
            activeSessions = [:]
            hasLoaded = false
            load()
        case .sceneBecameActive:
            isSceneInBackground = false
            openChats.forEach { $0.send(.sceneBecameActive) }
            // Coming back from the background asks now rather than waiting out the beat, which
            // the app stopped on the way in.
            startActiveSessionsPolling()
            refreshActiveSessions()
        case .sceneEnteredBackground:
            isSceneInBackground = true
            openChats.forEach { $0.send(.sceneEnteredBackground) }
            // Nothing is on screen while the app is away, so nothing is asked.
            stopActiveSessionsPolling()
        case .connectionMayHaveDropped:
            // A sleep or a handoff the scene never reported: the streams the chats kept are not
            // to be trusted, so every open chat catches up as it would on the scene's return.
            // What is running is left to the beat, which goes on asking once the system is back.
            openChats.forEach { $0.send(.connectionMayHaveDropped) }
        }
    }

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

    /// Reloads the agent list and the answer about what is running, and returns once both have
    /// settled, for pull to refresh.
    func refresh() async {
        load()
        await loadTask?.value
        await settleActiveSessions()
    }

    /// Waits until the read of what is running, if one is in flight, has settled. What the tab
    /// published is then what a caller reads back.
    func settleActiveSessions() async {
        await activeSessionReadTask?.value
    }

    /// Waits until the reconciliation of the server's sessions into local conversations, if one
    /// is in flight, has settled.
    func settleHistoryReconciliation() async {
        await historyReconcileTask?.value
    }
}

private extension KagentAgentsTabViewModel {
    /// Gives every session the server holds a local conversation and binding, and drops the
    /// conversations of sessions the server no longer holds. Runs on launch and on refresh, so a
    /// session started in the kagent UI or on another device shows up in recents.
    func reconcileAgentChatHistory() {
        historyReconcileTask?.cancel()
        historyReconcileTask = Task { [weak self] in
            await self?.reconcileAgentChatHistoryNow()
        }
    }

    func reconcileAgentChatHistoryNow() async {
        guard let repository, isSignedIn() else { return }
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
                if let binding = bindingsBySessionID[session.id] {
                    if binding.agentID != agentID {
                        try await conversationRepository.saveAgentBinding(
                            ConversationAgentBinding(
                                conversationId: binding.conversationId, agentID: agentID,
                                sessionID: binding.sessionID, lastTaskID: binding.lastTaskID
                            )
                        )
                        didChange = true
                    }
                    continue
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
                didChange = true
            }
            for binding in bindings {
                guard let sessionID = binding.sessionID, !liveSessionIDs.contains(sessionID) else { continue }
                guard conversationsByID[binding.conversationId] != nil else { continue }
                try await conversationRepository.delete(binding.conversationId)
                didChange = true
            }
            if didChange {
                NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
            }
        } catch {
            LogManager.error("Kagent chat history reconciliation failed category=chat")
        }
    }

    /// Lets the tab know when a chat starts streaming, so the stream cap can close the oldest.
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

private extension KagentAgentsTabViewModel {
    func load() {
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        guard isSignedIn() else {
            hasLoaded = true
            state = .signedOut
            isRefreshing = false
            loadTask = nil
            return
        }
        let isRefresh = hasLoaded
        if isRefresh {
            isRefreshing = true
        } else {
            state = .loading
        }
        let repository = repository ?? makeRepository()
        self.repository = repository
        loadTask = Task {
            defer { finish(generation) }
            do {
                let agents = try await repository.listAgents(namespace: nil)
                guard !Task.isCancelled else { return }
                hasLoaded = true
                state = agents.isEmpty ? .empty : .loaded(agents)
                // The agents the list shows are what the running marks belong to, so their answer
                // arrives with the list rather than on the beat after it.
                refreshActiveSessions()
                startActiveSessionsPolling()
                reconcileAgentChatHistory()
            } catch {
                guard !Task.isCancelled else { return }
                hasLoaded = true
                state = Self.state(for: error)
            }
        }
    }

    func finish(_ generation: Int) {
        // A load that a newer one replaced does not own the state anymore.
        guard generation == loadGeneration else { return }
        loadTask = nil
        isRefreshing = false
    }

    static func state(for error: any Error) -> State {
        guard let error = error as? KagentError else {
            return .failed(String(localized: "The agents could not be loaded. Try again."))
        }
        switch error {
        case .unauthenticated, .invalidConfiguration(.signedOut):
            return .signedOut
        default:
            return .failed(error.localizedDescription)
        }
    }
}

// MARK: - Running sessions

extension KagentAgentsTabViewModel {
    /// What the tab shows for one of an agent's sessions: `nil` when nothing is known to be
    /// unfinished. A chat this tab holds counts first, because what it streams or parks on is
    /// known here before any read of the server can say it, so a turn started on this device shows
    /// up at once. What the chat is not telling is the server's last answer.
    func activity(agentID: String, session sessionID: String) -> KagentActiveSession? {
        let chat = chats[sessionID]
            ?? newChats[agentID].flatMap { $0.session?.id == sessionID ? $0 : nil }
        if let chat, chat.session?.id == sessionID {
            if chat.isTurnActive {
                let taskIDs = chat.taskID.map { [$0] } ?? []
                return KagentActiveSession(sessionID: sessionID, state: .working, taskIDs: taskIDs)
            }
            if chat.isWaitingForAnswer {
                return KagentActiveSession(sessionID: sessionID, state: .inputRequired)
            }
        }
        return activeSessions[agentID]?.first { $0.sessionID == sessionID }
    }

    /// Sessions running or waiting across every agent, which is what the Mac sidebar counts.
    var activeSessionCount: Int {
        var agentIDs = Set(activeSessions.keys)
        agentIDs.formUnion(newChats.keys)
        for chat in chats.values { agentIDs.insert(chat.agent.id) }
        var count = 0
        for agentID in agentIDs {
            count += activity(agentID: agentID).count
        }
        return count
    }

    /// Every session of an agent the tab shows as running or waiting, with the chats it holds for
    /// that agent counted in.
    func activity(agentID: String) -> [KagentActiveSession] {
        var sessions = activeSessions[agentID] ?? []
        if let sessionID = newChats[agentID]?.session?.id {
            sessions.removeAll { $0.sessionID == sessionID }
            if let shown = activity(agentID: agentID, session: sessionID) {
                sessions.append(shown)
            }
        }
        for chat in chats.values where chat.agent.id == agentID {
            guard let sessionID = chat.session?.id else { continue }
            sessions.removeAll { $0.sessionID == sessionID }
            if let shown = activity(agentID: agentID, session: sessionID) {
                sessions.append(shown)
            }
        }
        return sessions
    }
}

private extension KagentAgentsTabViewModel {
    /// Starts or ends keeping what is running fresh for the Mac sidebar's count.
    func setSidebarWatching(_ watching: Bool) {
        isSidebarWatching = watching
        if watching {
            // The sidebar counts before the tab is ever shown, so the list is read for it.
            if !hasLoaded, loadTask == nil { load() }
            startActiveSessionsPolling()
            refreshActiveSessions()
        } else if !isTabOnScreen {
            stopActiveSessionsPolling()
        }
    }

    /// Whether anything shows what is running: the tab's views or the Mac sidebar's count, in an
    /// app that is in front.
    var keepsActivityFresh: Bool { !isSceneInBackground && (isTabOnScreen || isSidebarWatching) }

    /// Reads what is running now, superseding a read still in flight: a refresh the tab asked for
    /// is not left waiting on an answer that began before it knew the list. The task is kept so
    /// that pull to refresh can wait for it.
    func refreshActiveSessions() {
        guard keepsActivityFresh, isSignedIn() else { return }
        readGeneration += 1
        let generation = readGeneration
        activeSessionReadTask?.cancel()
        activeSessionReadTask = Task { [weak self] in
            await self?.readActiveSessions(generation: generation)
            guard let self, generation == self.readGeneration else { return }
            self.activeSessionReadTask = nil
        }
    }

    /// Starts the beat that keeps the answer fresh, while anything shows what is running and the
    /// session lasts. The beat waits out its interval before each read: whoever starts it reads
    /// once for it, so appearing and loading together ask once.
    func startActiveSessionsPolling() {
        guard keepsActivityFresh, isSignedIn(), activeSessionsTask == nil else { return }
        pollingGeneration += 1
        let generation = pollingGeneration
        let interval = activeSessionsInterval
        isPollingActiveSessions = true
        activeSessionsTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    // The tab is not held across the wait, so one the app dropped ends the beat on
                    // its own instead of keeping itself alive.
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard await self?.beat() ?? false else {
                    self?.noteBeatEnded(generation)
                    return
                }
            }
        }
    }

    /// Stops the beat and the read in flight. The answer stays: what was last known says more than
    /// nothing while the tab is away.
    func stopActiveSessionsPolling() {
        activeSessionsTask?.cancel()
        activeSessionsTask = nil
        activeSessionReadTask?.cancel()
        activeSessionReadTask = nil
        pollingGeneration += 1
        readGeneration += 1
        isPollingActiveSessions = false
    }

    /// One read on the beat, and whether the beat goes on: something shows what is running and
    /// the session lasts.
    func beat() async -> Bool {
        guard keepsActivityFresh, isSignedIn() else { return false }
        refreshActiveSessions()
        return true
    }

    /// A beat the tab ended itself no longer owns the polling state, unless a newer beat began.
    func noteBeatEnded(_ generation: Int) {
        guard generation == pollingGeneration else { return }
        activeSessionsTask = nil
        isPollingActiveSessions = false
    }

    /// Asks the server which of each listed agent's sessions are running or waiting. Agents are
    /// asked a few at a time, because one ask pages through every session the caller holds with
    /// that agent. A read that fails leaves the answer the tab had.
    func readActiveSessions(generation: Int) async {
        // A read the tab cancelled before this task ran, such as one the scene leaving stopped,
        // asks nothing.
        guard !Task.isCancelled, keepsActivityFresh, isSignedIn(), let repository, case .loaded(let agents) = state,
              !agents.isEmpty else { return }
        var answers: [String: [KagentActiveSession]] = [:]
        await withTaskGroup(of: (agentID: String, sessions: [KagentActiveSession]?).self) { group in
            var remaining = agents[...]
            for _ in 0..<Self.activeSessionsAgentLimit {
                guard let agent = remaining.popFirst() else { break }
                ask(&group, agent, repository)
            }
            while let (agentID, sessions) = await group.next() {
                answers[agentID] = sessions
                // A read the tab left behind, or one whose session ended, says nothing about a
                // list that is no longer the tab's.
                guard !Task.isCancelled, generation == readGeneration, isSignedIn() else {
                    group.cancelAll()
                    return
                }
                if let agent = remaining.popFirst() { ask(&group, agent, repository) }
            }
        }
        guard !Task.isCancelled, generation == readGeneration, isSignedIn() else { return }
        let listed = Set(agents.map(\.id))
        var next: [String: [KagentActiveSession]] = [:]
        for agentID in listed {
            // What the server answered replaces what the tab had; what it did not answer keeps the
            // answer it had, so a dropped read does not report a run stopped.
            next[agentID] = answers[agentID] ?? activeSessions[agentID] ?? []
        }
        activeSessions = next
    }

    func ask(
        _ group: inout TaskGroup<(agentID: String, sessions: [KagentActiveSession]?)>,
        _ agent: KagentAgentSummary,
        _ repository: any KagentRepository
    ) {
        group.addTask {
            (agent.id, try? await repository.activeSessions(agentID: agent.id))
        }
    }
}

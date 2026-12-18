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
/// The tab keeps each agent's chat for as long as the kagent session lasts. Going back to the
/// list, opening another agent, or leaving the tab closes nothing: a turn keeps streaming, and the
/// agent's chat is the same one when the user returns to it. The Mac sidebar rebuilds the tab's
/// views each time it shows them, so the open chat is kept here rather than in a view.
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
        case refreshTapped
        case retryTapped
        /// The kagent session began or ended, so the list, the client it came from, and the open
        /// chats are stale.
        case sessionChanged
        /// The app came back to the foreground, which every open chat hears, on screen or not.
        case sceneBecameActive
        /// The app left the foreground.
        case sceneEnteredBackground
    }

    typealias IsSignedIn = @MainActor @Sendable () -> Bool
    typealias MakeRepository = @MainActor () -> any KagentRepository
    typealias MakeChat = @MainActor (KagentAgentSummary) -> KagentChatViewModel

    // MARK: - Properties

    private(set) var state: State = .loading
    /// A later load is in flight over a list that is already on screen.
    private(set) var isRefreshing = false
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
    /// Each agent's chat, by the agent's `namespace/name`. A view asks for one while it renders,
    /// so creating it is not a change anything observes.
    @ObservationIgnored private var chats: [String: KagentChatViewModel] = [:]

    // MARK: - Init

    /// - parameter makeRepository: Builds the repository of the session at hand. It is called
    ///   again after `sessionChanged`, because a repository is bound to the server it was built for.
    /// - parameter makeChat: Builds an agent's chat the first time the tab opens it, for the
    ///   server of the session at hand.
    init(
        makeRepository: @escaping MakeRepository = ConnectKagentRepository.liveOrUnconfigured,
        makeChat: @escaping MakeChat = { KagentChatViewModel(agent: $0) },
        isSignedIn: @escaping IsSignedIn = { KagentAuthManager.shared.isSignedIn }
    ) {
        self.makeRepository = makeRepository
        self.makeChat = makeChat
        self.isSignedIn = isSignedIn
    }

    isolated deinit {
        loadTask?.cancel()
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            guard !hasLoaded else { return }
            load()
        case .refreshTapped, .retryTapped:
            load()
        case .sessionChanged:
            // Nothing of the previous session stays: not its agents, not its chats, and not the
            // client that would go on asking the server it was built for.
            repository = nil
            openAgent = nil
            // A chat streaming off screen would hold its stream open after it is dropped.
            chats.values.forEach { $0.send(.signedOut) }
            chats = [:]
            hasLoaded = false
            load()
        case .sceneBecameActive:
            chats.values.forEach { $0.send(.sceneBecameActive) }
        case .sceneEnteredBackground:
            chats.values.forEach { $0.send(.sceneEnteredBackground) }
        }
    }

    /// The agent's chat: the one the tab opened before, or a new one.
    func chat(for agent: KagentAgentSummary) -> KagentChatViewModel {
        if let chat = chats[agent.id] { return chat }
        let chat = makeChat(agent)
        chats[agent.id] = chat
        return chat
    }

    /// Reloads and returns once that load has settled, for pull to refresh.
    func refresh() async {
        load()
        await loadTask?.value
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

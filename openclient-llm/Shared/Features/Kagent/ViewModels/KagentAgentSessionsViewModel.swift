//
//  KagentAgentSessionsViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The chats the signed-in user holds with one agent, listed the way the Chats history lists
/// conversations. The sessions live on the kagent server and are read again each time the list
/// appears, so a chat started from it is listed on the way back.
@Observable
@MainActor
final class KagentAgentSessionsViewModel {
    // MARK: - Types

    enum State: Equatable {
        /// Nothing is on screen yet and a load is in flight.
        case loading
        /// The sessions, the one updated last first.
        case loaded([KagentSessionSummary])
        case empty
        /// The list could not be loaded. The message is localized and never carries a server payload.
        case failed(String)
        /// There is no signed-in kagent session to list chats for.
        case signedOut
    }

    enum Event {
        /// The list appeared: first, or again once a chat it opened was closed.
        case viewAppeared
        case refreshTapped
        case retryTapped
    }

    typealias IsSignedIn = @MainActor () -> Bool

    // MARK: - Properties

    let agent: KagentAgentSummary
    private(set) var state: State = .loading
    /// A later load is in flight over a list that is already on screen.
    private(set) var isRefreshing = false
    /// The unfinished tasks the server last said each session holds, running or waiting for an
    /// answer, by the session's id. It is read with the list, and a read that failed leaves the
    /// answer the list had, so a run is not reported stopped only because the server did not
    /// answer. `activity(sessionID:)` is what the rows read.
    private(set) var activeSessions: [String: [KagentActiveSession]] = [:]

    /// The day sections of the loaded sessions.
    var sections: [KagentSessionSection] {
        guard case .loaded(let sessions) = state else { return [] }
        return KagentSessionSection.group(sessions)
    }

    private let repository: any KagentRepository
    private let isSignedIn: IsSignedIn
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0

    // MARK: - Init

    /// - parameter repository: Defaults to the live repository for the configured server. Without
    ///   a valid server URL every call fails as unconfigured, which the list reports.
    init(
        agent: KagentAgentSummary,
        repository: (any KagentRepository)? = nil,
        isSignedIn: @escaping IsSignedIn = { KagentAuthManager.shared.isSignedIn }
    ) {
        self.agent = agent
        self.repository = repository ?? ConnectKagentRepository.liveOrUnconfigured()
        self.isSignedIn = isSignedIn
    }

    isolated deinit {
        loadTask?.cancel()
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .viewAppeared, .refreshTapped, .retryTapped:
            load()
        }
    }

    /// What a row shows for a session: `nil` when nothing is known to be unfinished. When a
    /// session holds more than one unfinished task, the run going on comes before a question, as
    /// `activeSessions(agentID:)` keeps it and the Agents tab reads it.
    func activity(sessionID: String) -> KagentActiveSession? {
        let unfinished = activeSessions[sessionID] ?? []
        return unfinished.first { $0.isRunning } ?? unfinished.first
    }

    /// Reloads the list and what is running, and returns once both have settled, for pull to
    /// refresh.
    func refresh() async {
        load()
        await loadTask?.value
    }

    // MARK: - Order

    /// The session updated last comes first. Sessions the server did not date follow, in its order.
    static func newestFirst(_ sessions: [KagentSessionSummary]) -> [KagentSessionSummary] {
        sessions.enumerated().sorted { lhs, rhs in
            switch (lhs.element.updatedAt, rhs.element.updatedAt) {
            case let (left?, right?) where left != right: left > right
            case (.some, nil): true
            case (nil, .some): false
            default: lhs.offset < rhs.offset
            }
        }.map(\.element)
    }
}

// MARK: - Private

private extension KagentAgentSessionsViewModel {
    func load() {
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        guard isSignedIn() else {
            state = .signedOut
            activeSessions = [:]
            isRefreshing = false
            loadTask = nil
            return
        }
        // A list on screen stays while it is read again; anything else gives way to the spinner.
        switch state {
        case .loaded, .empty:
            isRefreshing = true
        case .loading, .failed, .signedOut:
            state = .loading
        }
        let repository = repository
        let agentID = agent.id
        loadTask = Task {
            defer { finish(generation) }
            do {
                let sessions = try await repository.listSessions(agentID: agentID)
                guard !Task.isCancelled else { return }
                state = sessions.isEmpty ? .empty : .loaded(Self.newestFirst(sessions))
                await readActiveSessions(repository, agentID: agentID)
            } catch {
                guard !Task.isCancelled else { return }
                state = Self.state(for: error)
            }
        }
    }

    /// Asks which of the listed sessions are running or waiting, as the tab does for every
    /// agent. The list is on screen while this is read, and a read that fails says nothing.
    func readActiveSessions(_ repository: any KagentRepository, agentID: String) async {
        guard let unfinished = try? await repository.activeSessions(agentID: agentID), !Task.isCancelled else { return }
        activeSessions = Dictionary(grouping: unfinished, by: \.sessionID)
    }

    func finish(_ generation: Int) {
        // A load that a newer one replaced does not own the state anymore.
        guard generation == loadGeneration else { return }
        loadTask = nil
        isRefreshing = false
    }

    static func state(for error: any Error) -> State {
        guard let error = error as? KagentError else {
            return .failed(String(localized: "The chats could not be loaded. Try again."))
        }
        switch error {
        case .unauthenticated, .invalidConfiguration(.signedOut):
            return .signedOut
        default:
            return .failed(error.localizedDescription)
        }
    }
}

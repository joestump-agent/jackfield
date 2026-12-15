//
//  KagentAgentsTabViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The Agents tab: the agents the signed-in user can chat with.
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
        /// The kagent session began or ended, so the list and the client it came from are stale.
        case sessionChanged
    }

    typealias IsSignedIn = @MainActor @Sendable () -> Bool
    typealias MakeRepository = @MainActor () -> any KagentRepository

    // MARK: - Properties

    private(set) var state: State = .loading
    /// A later load is in flight over a list that is already on screen.
    private(set) var isRefreshing = false

    /// Whether a kagent session exists. The view reads it while it renders, so it sees the
    /// session begin or end and reports that with `sessionChanged`.
    var hasSession: Bool { isSignedIn() }

    private let makeRepository: MakeRepository
    /// Built for the server configured when the session began; a new session builds a new one.
    private var repository: (any KagentRepository)?
    private let isSignedIn: IsSignedIn
    private var hasLoaded = false
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0

    // MARK: - Init

    /// - parameter makeRepository: Builds the repository of the session at hand. It is called
    ///   again after `sessionChanged`, because a repository is bound to the server it was built for.
    init(
        makeRepository: @escaping MakeRepository = KagentAgentsTabViewModel.liveRepository,
        isSignedIn: @escaping IsSignedIn = { KagentAuthManager.shared.isSignedIn }
    ) {
        self.makeRepository = makeRepository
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
            // Nothing of the previous session stays: not its agents, and not the client that
            // would go on asking the server it was built for.
            repository = nil
            hasLoaded = false
            load()
        }
    }

    /// Reloads and returns once that load has settled, for pull to refresh.
    func refresh() async {
        load()
        await loadTask?.value
    }

    // MARK: - Private

    private static func liveRepository() -> any KagentRepository {
        let configuration = SettingsManager().getKagentServerConfiguration()
        do {
            let apiClient = try KagentAPIClient(
                serverURL: configuration.serverURL, tokenProvider: KagentAuthManager.shared
            )
            return ConnectKagentRepository(apiClient: apiClient)
        } catch {
            return UnconfiguredKagentRepository(error: error)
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

/// The repository of a kagent configuration no request can be built from. Every call fails
/// with the configuration problem, which is what the tab shows.
private struct UnconfiguredKagentRepository: KagentRepository {
    let error: any Error

    func currentUser() async throws -> KagentUser { throw error }

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] { throw error }

    func getAgent(id: String) async throws -> KagentAgentDetail { throw error }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] { throw error }

    func getSession(id: String) async throws -> KagentSessionSummary { throw error }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary { throw error }

    func streamTurn(sessionID: String, agentID: String, text: String) async throws -> KagentTurnStream { throw error }
}

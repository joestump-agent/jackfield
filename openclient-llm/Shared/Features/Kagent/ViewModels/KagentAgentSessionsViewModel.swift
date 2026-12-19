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
        /// Deletes a chat on the server, which ends any turn still going in it.
        case deleteRequested(sessionID: String)
        /// Stops the turns the agent still has going or parked in a chat, and keeps the chat.
        case stopRequested(sessionID: String)
    }

    /// A delete or a stop the server refused, shown once and cleared as its alert is dismissed.
    enum ActionFailure: Equatable {
        case delete(String)
        case stop(String)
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
    /// The sessions a delete is in flight for. Their rows stay on screen until the server answers.
    private(set) var deletingSessionIDs: Set<String> = []
    /// The sessions a stop is in flight for.
    private(set) var stoppingSessionIDs: Set<String> = []
    /// A delete or a stop that failed. The message is localized and never carries a server
    /// payload; `nil` once its alert was dismissed.
    var actionFailure: ActionFailure?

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
        case .deleteRequested(let sessionID):
            delete(sessionID)
        case .stopRequested(let sessionID):
            stop(sessionID)
        }
    }

    func isDeleting(sessionID: String) -> Bool {
        deletingSessionIDs.contains(sessionID)
    }

    func isStopping(sessionID: String) -> Bool {
        stoppingSessionIDs.contains(sessionID)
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

    /// Deletes a chat on the server. The server ends the turns still going in it, so this is also
    /// how a run that got away is got rid of. The row leaves the list once the server agrees;
    /// a refusal keeps it and is reported, because the chat is still there.
    private func delete(_ sessionID: String) {
        guard case .loaded(let sessions) = state, sessions.contains(where: { $0.id == sessionID }),
              !deletingSessionIDs.contains(sessionID) else { return }
        deletingSessionIDs.insert(sessionID)
        Task {
            defer { deletingSessionIDs.remove(sessionID) }
            do {
                try await repository.deleteSession(id: sessionID)
            } catch {
                // A session that is already gone is the outcome that was wanted; any other refusal
                // means the server still holds the chat, so the list still shows it.
                guard (error as? KagentError) == .notFound else {
                    actionFailure = .delete(Self.actionFailureMessage(for: error))
                    return
                }
            }
            guard case .loaded(let sessions) = state else { return }
            let remaining = sessions.filter { $0.id != sessionID }
            state = remaining.isEmpty ? .empty : .loaded(remaining)
            activeSessions.removeValue(forKey: sessionID)
        }
    }

    /// Stops every turn the server last said the chat holds, running or parked on a question, and
    /// keeps the chat. A turn that ended before the stop reached it is not a failure; a stop the
    /// server did not confirm is, since the run may still be going.
    private func stop(_ sessionID: String) {
        let taskIDs = Set((activeSessions[sessionID] ?? []).flatMap(\.taskIDs))
        guard !stoppingSessionIDs.contains(sessionID) else { return }
        // A row marked running or waiting whose tasks the server named no id for can only be
        // reported: nothing can be cancelled for it.
        guard !taskIDs.isEmpty else {
            actionFailure = .stop(Self.stopUnconfirmedMessage)
            return
        }
        stoppingSessionIDs.insert(sessionID)
        let repository = repository
        let agentID = agent.id
        Task {
            defer { stoppingSessionIDs.remove(sessionID) }
            var isUnconfirmed = false
            for taskID in taskIDs {
                do {
                    _ = try await repository.cancelTurn(sessionID: sessionID, agentID: agentID, taskID: taskID)
                } catch KagentError.notFound, KagentError.failedPrecondition {
                    // The run had already ended: there is nothing left to stop.
                } catch {
                    isUnconfirmed = true
                }
            }
            if isUnconfirmed {
                actionFailure = .stop(Self.stopUnconfirmedMessage)
            }
            // What is running is read again, so the row's mark follows the server's answer.
            await readActiveSessions(repository, agentID: agentID)
        }
    }

    /// Asks which of the listed sessions are running or waiting, as the tab does for every
    /// agent. The list is on screen while this is read, and a read that fails says nothing.
    func readActiveSessions(_ repository: any KagentRepository, agentID: String) async {
        guard let unfinished = try? await repository.activeSessions(agentID: agentID), !Task.isCancelled else { return }
        activeSessions = Dictionary(grouping: unfinished, by: \.sessionID)
    }

    static let stopUnconfirmedMessage = String(localized: "The agent may still be running on the server.")

    static func actionFailureMessage(for error: any Error) -> String {
        (error as? KagentError)?.localizedDescription
            ?? String(localized: "The server could not be reached. Try again.")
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

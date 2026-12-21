//
//  ChatTargetAgentsModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

// MARK: - ChatTargetAgentsModel

/// The Agents section of the chat's target picker: the agents of the signed-in kagent server,
/// the sign-in the user is asked for while signed out, or nothing when no kagent server is
/// configured. The section is read once per appearance and again after the sign-in or the server
/// changes, or when a failed read is retried.
@Observable
@MainActor
final class ChatTargetAgentsModel {
    // MARK: - Types

    enum State: Equatable {
        case idle
        case loading
        case loaded([ChatTargetAgent])
        /// The list could not be loaded. The message is localized and never carries a server payload.
        case failed(String)
        /// There is no signed-in kagent session, so the section offers sign-in.
        case signedOut
        /// No kagent server is configured, so the section is hidden.
        case unconfigured
    }

    // MARK: - Properties

    private(set) var state: State = .idle
    private(set) var isSigningIn = false

    private let settingsManager: SettingsManagerProtocol
    private let makeRepository: @MainActor () -> any KagentRepository
    private let a2aAgentStore: A2AAgentStoreProtocol
    private let isSignedIn: @MainActor () -> Bool
    private let performSignIn: @MainActor () async throws -> Void
    private var loadTask: Task<Void, Never>?
    private var hasLoaded = false

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        makeRepository: @escaping @MainActor () -> any KagentRepository = ConnectKagentRepository.liveOrUnconfigured,
        a2aAgentStore: A2AAgentStoreProtocol = A2AAgentStore.shared,
        isSignedIn: @escaping @MainActor () -> Bool = { KagentAuthManager.shared.isSignedIn },
        performSignIn: @escaping @MainActor () async throws -> Void = { try await KagentAuthManager.shared.signIn() }
    ) {
        self.settingsManager = settingsManager
        self.makeRepository = makeRepository
        self.a2aAgentStore = a2aAgentStore
        self.isSignedIn = isSignedIn
        self.performSignIn = performSignIn
    }

    isolated deinit {
        loadTask?.cancel()
    }

    // MARK: - Functions

    /// Whether the section is shown at all: hidden when no kagent server is configured.
    var isSectionVisible: Bool {
        state != .unconfigured
    }

    /// Re-reads the configuration and the sign-in, and reads the agents when they were never read
    /// or the read is forced by a sign-in change, a server change, or a retry.
    func load(force: Bool = false) {
        let configuration = settingsManager.getKagentServerConfiguration()
        guard !configuration.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            hasLoaded = false
            loadTask?.cancel()
            loadTask = nil
            state = .unconfigured
            return
        }
        guard isSignedIn() else {
            hasLoaded = false
            loadTask?.cancel()
            loadTask = nil
            state = .signedOut
            return
        }
        guard force || !hasLoaded else { return }
        loadTask?.cancel()
        if !hasLoaded { state = .loading }
        hasLoaded = true
        let repository = makeRepository()
        let storedAgents = a2aAgentStore.listAgents().map(ChatTargetAgent.a2a)
        loadTask = Task { [weak self] in
            do {
                let agents = try await repository.listAgents(namespace: nil).map(ChatTargetAgent.kagent)
                guard let self, !Task.isCancelled else { return }
                self.state = .loaded(storedAgents + agents)
            } catch {
                guard let self, !Task.isCancelled else { return }
                let failure = error as? KagentError ?? .unknown(code: .unknown)
                self.state = .loaded(storedAgents)
                if storedAgents.isEmpty {
                    self.state = .failed(failure.localizedDescription)
                }
            }
        }
    }

    /// Runs the kagent sign-in from the section, and reads the agents once it completes.
    func signInTapped() {
        guard !isSigningIn else { return }
        isSigningIn = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isSigningIn = false }
            do {
                try await self.performSignIn()
                self.hasLoaded = false
                self.load(force: true)
            } catch KagentAuthError.signInCancelled {
                // The user closed the sign-in window; nothing to report.
            } catch {
                self.state = .failed(error.localizedDescription)
            }
        }
    }
}


nonisolated enum ChatTargetAgent: Identifiable, Equatable, Sendable {
    case kagent(KagentAgentSummary)
    case a2a(A2AAgentRecord)

    var id: String {
        switch self {
        case .kagent(let agent): agent.id
        case .a2a(let agent): agent.id
        }
    }

    var displayName: String {
        switch self {
        case .kagent(let agent): agent.name
        case .a2a(let agent): agent.name
        }
    }
}

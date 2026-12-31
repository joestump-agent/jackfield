//
//  ChatTargetAgentsModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - ChatTargetAgentsModel

/// The Agents section of the chat's target picker, sourced from saved A2A agent cards.
@Observable
@MainActor
final class ChatTargetAgentsModel {
    enum State: Equatable {
        case idle
        case loading
        case loaded([ChatTargetAgent])
        case failed(String)
        case unconfigured
    }

    private(set) var state: State = .idle
    /// The agent whose OpenID Connect sign-in is in flight, if any. Only one browser flow runs at
    /// a time, so a single id names the agent being signed in.
    private(set) var signingInAgentID: String?

    private let a2aAgentStore: A2AAgentStoreProtocol

    init(a2aAgentStore: A2AAgentStoreProtocol = A2AAgentStore.shared) {
        self.a2aAgentStore = a2aAgentStore
    }

    var isSectionVisible: Bool {
        if case .loaded(let agents) = state { return !agents.isEmpty }
        return state != .unconfigured
    }

    func load(force: Bool = false) {
        let records = a2aAgentStore.listAgents()
        let agents = records.map(ChatTargetAgent.a2a)
        state = agents.isEmpty ? .unconfigured : .loaded(agents)
    }

    /// Whether the picker offers Sign In for the agent: an OpenID Connect agent with no
    /// credential the send path can use. The store's answer is observed, so the row follows a
    /// sign-in or sign-out made anywhere in the app.
    func needsSignIn(_ agent: ChatTargetAgent) -> Bool {
        guard case .a2a(let record) = agent, record.authentication == .openIDConnect else { return false }
        return !a2aAgentStore.isSignedIn(record)
    }

    /// Starts the OpenID Connect sign-in for an agent that needs it. The callback arrives through
    /// the app's URL scheme and resumes the flow the store's manager started.
    func signInTapped(for agent: ChatTargetAgent) {
        guard case .a2a(let record) = agent else { return }
        guard record.authentication == .openIDConnect else { return }
        guard signingInAgentID == nil else { return }
        signingInAgentID = record.id
        let store = a2aAgentStore
        Task { [weak self] in
            defer {
                Task { @MainActor in self?.signingInAgentID = nil }
            }
            _ = try? await store.oidcManager(for: record).signIn()
        }
    }
}

nonisolated enum ChatTargetAgent: Identifiable, Equatable, Sendable {
    case a2a(A2AAgentRecord)

    var id: String {
        switch self {
        case .a2a(let agent): agent.id
        }
    }

    var displayName: String {
        switch self {
        case .a2a(let agent): agent.name
        }
    }
}

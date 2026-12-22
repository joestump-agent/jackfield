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
    private(set) var isSigningIn = false

    private let a2aAgentStore: A2AAgentStoreProtocol

    init(a2aAgentStore: A2AAgentStoreProtocol = A2AAgentStore.shared) {
        self.a2aAgentStore = a2aAgentStore
    }

    var isSectionVisible: Bool {
        if case .loaded(let agents) = state { return !agents.isEmpty }
        return state != .unconfigured
    }

    func load(force: Bool = false) {
        let agents = a2aAgentStore.listAgents().map(ChatTargetAgent.a2a)
        state = agents.isEmpty ? .unconfigured : .loaded(agents)
    }

    func signInTapped() {}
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

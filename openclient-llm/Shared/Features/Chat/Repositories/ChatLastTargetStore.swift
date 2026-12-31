//
//  ChatLastTargetStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - ChatLastTargetStore

/// Remembers the chat target New Chat opens with, so a new chat follows the last target used.
/// The model side needs no memory of its own — the selected model is a saved preference already —
/// so the store only records which kind was used last and, for an agent, which one.
nonisolated struct ChatLastTargetStore: @unchecked Sendable {
    // MARK: - Types

    enum Target: Equatable {
        case model
        case agent(A2AAgentSummary)
    }

    /// The stored shape of a target: the agent rides inside it, so an older build that reads the
    /// record sees a plain model target rather than failing to decode it.
    struct StoredTarget: Codable {
        var kind: String
        var agent: A2AAgentSummary?

        var target: Target {
            guard kind == "agent", let agent else { return .model }
            return .agent(agent)
        }

        init(target: Target) {
            switch target {
            case .model:
                kind = "model"
                agent = nil
            case .agent(let agent):
                kind = "agent"
                self.agent = agent
            }
        }
    }

    // MARK: - Properties

    static let shared = ChatLastTargetStore()

    private let defaults: UserDefaults

    // MARK: - Init

    init(defaults: UserDefaults = AppDataLocation.defaults) {
        self.defaults = defaults
    }

    // MARK: - Functions

    /// The last target used, `nil` when none is remembered yet.
    func load() -> Target? {
        guard let data = defaults.data(forKey: Self.lastChatTargetKey),
              let stored = try? JSONDecoder().decode(StoredTarget.self, from: data) else { return nil }
        return stored.target
    }

    /// Remembers `target` as the last target used.
    func save(_ target: Target) {
        guard let data = try? JSONEncoder().encode(StoredTarget(target: target)) else { return }
        defaults.set(data, forKey: Self.lastChatTargetKey)
    }

    private static let lastChatTargetKey = "ChatLastTargetStore.lastChatTarget"
}

//
//  AgentToolContext.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - MCPLoadedToolStore

/// Keeps the in-memory MCP selection for each conversation. The wire order is stable; recency is tracked separately
/// so reusing a tool does not reorder provider-facing definitions.
actor MCPLoadedToolStore {
    static let capacity = 16

    private struct Entry {
        var names: [String] = []
        var lastUsed: [String: Int] = [:]
        var clock = 0
    }

    private var entries: [String: Entry] = [:]

    func loadedTools(for conversation: String) -> [String] {
        entries[conversation]?.names ?? []
    }

    @discardableResult
    func update(selected: [String], used: [String], for conversation: String) -> [String] {
        var entry = entries[conversation] ?? Entry()
        var names: [String] = []
        var seen = Set<String>()
        for name in selected where seen.insert(name).inserted {
            names.append(name)
        }

        entry.clock += 1
        let recentlyUsed = Set(used)
        for name in names where recentlyUsed.contains(name) {
            entry.lastUsed[name] = entry.clock
        }
        if names.count > Self.capacity {
            let overflow = names.count - Self.capacity
            let evictionOrder = names.enumerated().sorted { left, right in
                let leftUse = entry.lastUsed[left.element] ?? 0
                let rightUse = entry.lastUsed[right.element] ?? 0
                if leftUse != rightUse { return leftUse < rightUse }
                return left.offset < right.offset
            }
            let evicted = Set(evictionOrder.prefix(overflow).map(\.element))
            names.removeAll { evicted.contains($0) }
        }
        entry.names = names
        entry.lastUsed = entry.lastUsed.filter { names.contains($0.key) }
        entries[conversation] = entry
        return names
    }
}

// MARK: - AgentLoopBudget

/// How far one agent loop may run: completion rounds, tool calls in total, and tool calls accepted in
/// one round. Chat tools finish in a few rounds; a coding task reads, edits and verifies across many.
nonisolated struct AgentLoopBudget: Sendable, Equatable {
    static let standard = AgentLoopBudget(maxIterations: 15, maxToolCalls: 20, maxToolCallsPerIteration: 8)
    static let coding = AgentLoopBudget(maxIterations: 100, maxToolCalls: 250, maxToolCallsPerIteration: 16)

    let maxIterations: Int
    let maxToolCalls: Int
    let maxToolCallsPerIteration: Int
}

// MARK: - AgentToolContext

nonisolated struct AgentToolContext: Sendable {
    let toolRegistry: ToolRegistry
    let additionalExecutionTime: Duration
    let loopBudget: AgentLoopBudget
    let isConfigurationCurrent: @MainActor @Sendable () -> Bool
    let userQuestionResponder: (any UserQuestionResponding)?
    let conversationID: UUID?
    let loadedMCPToolStore: MCPLoadedToolStore?

    init(
        toolRegistry: ToolRegistry,
        additionalExecutionTime: Duration = .zero,
        loopBudget: AgentLoopBudget = .standard,
        isConfigurationCurrent: @escaping @MainActor @Sendable () -> Bool = { true },
        userQuestionResponder: (any UserQuestionResponding)? = nil,
        conversationID: UUID? = nil,
        loadedMCPToolStore: MCPLoadedToolStore? = nil
    ) {
        self.toolRegistry = toolRegistry
        self.additionalExecutionTime = additionalExecutionTime
        self.loopBudget = loopBudget
        self.isConfigurationCurrent = isConfigurationCurrent
        self.userQuestionResponder = userQuestionResponder
        self.conversationID = conversationID
        self.loadedMCPToolStore = loadedMCPToolStore
    }
}

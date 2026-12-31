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

        mutating func markUsed(_ used: [String]) {
            for name in used where names.contains(name) {
                clock += 1
                lastUsed[name] = clock
            }
        }
    }

    private var entries: [String: Entry] = [:]

    func loadedTools(for conversation: String) -> [String] {
        entries[conversation]?.names ?? []
    }

    /// The loaded names, most recently used first, for deciding what to keep when not everything fits.
    func recentTools(for conversation: String) -> [String] {
        guard let entry = entries[conversation] else { return [] }
        return entry.names.sorted { (entry.lastUsed[$0] ?? 0) > (entry.lastUsed[$1] ?? 0) }
    }

    /// `used` lists the least recently used name first.
    func markUsed(_ used: [String], for conversation: String) {
        guard var entry = entries[conversation] else { return }
        entry.markUsed(used)
        entries[conversation] = entry
    }

    /// Replaces the selection. `used` lists the least recently used name first.
    @discardableResult
    func update(selected: [String], used: [String], for conversation: String) -> [String] {
        var entry = entries[conversation] ?? Entry()
        var names: [String] = []
        var seen = Set<String>()
        for name in selected where seen.insert(name).inserted {
            names.append(name)
        }

        entry.names = names
        entry.markUsed(used)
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
    /// The model's output-token limit, which also bounds the summaries the loop requests mid-turn.
    let maxOutputTokens: Int?
    let isConfigurationCurrent: @MainActor @Sendable () -> Bool
    let userQuestionResponder: (any UserQuestionResponding)?
    let conversationID: UUID?
    let loadedMCPToolStore: MCPLoadedToolStore?

    init(
        toolRegistry: ToolRegistry,
        additionalExecutionTime: Duration = .zero,
        loopBudget: AgentLoopBudget = .standard,
        maxOutputTokens: Int? = nil,
        isConfigurationCurrent: @escaping @MainActor @Sendable () -> Bool = { true },
        userQuestionResponder: (any UserQuestionResponding)? = nil,
        conversationID: UUID? = nil,
        loadedMCPToolStore: MCPLoadedToolStore? = nil
    ) {
        self.toolRegistry = toolRegistry
        self.additionalExecutionTime = additionalExecutionTime
        self.loopBudget = loopBudget
        self.maxOutputTokens = maxOutputTokens
        self.isConfigurationCurrent = isConfigurationCurrent
        self.userQuestionResponder = userQuestionResponder
        self.conversationID = conversationID
        self.loadedMCPToolStore = loadedMCPToolStore
    }
}

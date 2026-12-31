//
//  AgentToolContext.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

nonisolated private func durationSeconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
}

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
    static let standard = AgentLoopBudget(maxIterations: 25, maxToolCalls: 50, maxToolCallsPerIteration: 8)
    static let coding = AgentLoopBudget(maxIterations: 100, maxToolCalls: 250, maxToolCallsPerIteration: 16)

    let maxIterations: Int
    let maxToolCalls: Int
    let maxToolCallsPerIteration: Int

    /// The hard limit a finished tool round reached, which leaves only a final completion without tools.
    func exhaustedResource(
        roundsUsed: Int, toolCallsUsed: Int, hasRejectedCalls: Bool
    ) -> AgentLoopBudgetResource? {
        if toolCallsUsed >= maxToolCalls { return .toolCalls }
        if hasRejectedCalls { return .toolsPerRound }
        return roundsUsed + 1 >= maxIterations ? .rounds : nil
    }
}

// MARK: - AgentLoopRunway

enum AgentLoopBudgetResource: Sendable {
    case rounds
    case toolCalls
    case toolsPerRound
    case activeTime
}

/// Serializes runway state shared by the loop and the active-time controller. Warnings are queued here so a notice
/// produced during a round is delivered as a system message with the next request, never added to the saved transcript.
actor AgentLoopRunway {
    private let budget: AgentLoopBudget
    private let activeTime: Duration
    private let continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    private var emittedThresholds: Set<Int> = []
    private var hasEmittedActiveTimeWarning = false
    private var hasReportedExhaustion = false
    private var pendingWarnings: [String] = []
    private var roundsUsed = 0
    private var toolCallsUsed = 0
    private var hasSkippedToolCalls = false

    init(
        budget: AgentLoopBudget,
        activeTime: Duration,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) {
        self.budget = budget
        self.activeTime = activeTime
        self.continuation = continuation
    }

    func updateProgress(roundsUsed: Int, toolCallsUsed: Int) {
        self.roundsUsed = roundsUsed
        self.toolCallsUsed = toolCallsUsed
    }

    func recordSkippedToolCalls() {
        hasSkippedToolCalls = true
    }

    func roundWarnings(
        roundsUsed: Int,
        toolCallsUsed: Int,
        activeTimeRemaining: Duration
    ) {
        updateProgress(roundsUsed: roundsUsed, toolCallsUsed: toolCallsUsed)
        // One round can cross both thresholds, for example a parallel batch. One notice then covers both.
        let crossed = [75, 90].filter { !emittedThresholds.contains($0) && hasReached($0) }
        if !crossed.isEmpty {
            emittedThresholds.formUnion(crossed)
            emitWarning(activeTimeRemaining: activeTimeRemaining)
        }
        activeTimeWarning(remaining: activeTimeRemaining)
    }

    func activeTimeWarning(remaining: Duration) {
        guard !hasEmittedActiveTimeWarning, !hasReportedExhaustion,
              activeTime > .zero, remaining > .zero,
              durationSeconds(remaining) <= durationSeconds(activeTime) * 0.1 else { return }
        hasEmittedActiveTimeWarning = true
        emitWarning(activeTimeRemaining: remaining)
    }

    func drainPendingWarnings() -> [String] {
        let warnings = pendingWarnings
        pendingWarnings = []
        return warnings
    }

    /// Explains the limit once. With an answer the turn did not fail, so the text only says what the limit changed.
    func reportExhaustion(_ resource: AgentLoopBudgetResource, toolCallCount: Int, hasAnswer: Bool = false) {
        guard !hasReportedExhaustion else { return }
        hasReportedExhaustion = true
        let message = hasAnswer
            ? Self.answeredMessage(resource, hasSkippedToolCalls: hasSkippedToolCalls, budget: budget)
            : Self.exhaustionMessage(resource, toolCallCount: toolCallCount, budget: budget)
        continuation.yield(.budgetExhausted(message))
    }

    /// Explains the timeout and ends the stream in one step, so the loop cannot add text after the explanation.
    func finishActiveTimeExhausted() {
        reportExhaustion(.activeTime, toolCallCount: toolCallsUsed)
        continuation.finish(throwing: AgentStreamError.timedOut)
    }

    private func hasReached(_ threshold: Int) -> Bool {
        let roundReached = budget.maxIterations > 0
            && Double(roundsUsed) / Double(budget.maxIterations) >= Double(threshold) / 100
        let toolReached = budget.maxToolCalls > 0
            && Double(toolCallsUsed) / Double(budget.maxToolCalls) >= Double(threshold) / 100
        return roundReached || toolReached
    }

    private func emitWarning(activeTimeRemaining: Duration) {
        let message = warningMessage(activeTimeRemaining: activeTimeRemaining)
        pendingWarnings.append(message)
        continuation.yield(.budgetWarning(message))
    }

    private func warningMessage(activeTimeRemaining: Duration) -> String {
        let remainingRounds = max(0, budget.maxIterations - roundsUsed)
        let remainingToolCalls = max(0, budget.maxToolCalls - toolCallsUsed)
        let minutes = activeTimeRemaining > .zero
            ? max(1, Int((durationSeconds(activeTimeRemaining) / 60).rounded(.up)))
            : 0
        return String(localized: """
            Agent loop runway: rounds left: \(remainingRounds), tool calls left: \(remainingToolCalls), \
            minutes left: \(minutes).
            Checkpoint your work or ask to continue.
            """)
    }

    private static func answeredMessage(
        _ resource: AgentLoopBudgetResource, hasSkippedToolCalls: Bool, budget: AgentLoopBudget
    ) -> String {
        switch resource {
        case .toolsPerRound:
            return String(localized: """
                Some tool calls were skipped because of the limit of \(budget.maxToolCallsPerIteration) per round.
                """)
        case .toolCalls where hasSkippedToolCalls:
            return String(localized: """
                Some tool calls were skipped because of the limit of \(budget.maxToolCalls) per turn.
                """)
        case .toolCalls:
            return String(localized: """
                This answer was written at the limit of \(budget.maxToolCalls) tool calls per turn.
                """)
        case .rounds, .activeTime:
            return String(localized: """
                This answer was written at the limit of \(budget.maxIterations) rounds per turn.
                """)
        }
    }

    private static func exhaustionMessage(
        _ resource: AgentLoopBudgetResource,
        toolCallCount: Int,
        budget: AgentLoopBudget
    ) -> String {
        switch resource {
        case .rounds:
            return String(localized: """
                The agent stopped because its round budget ran out after \(budget.maxIterations) rounds \
                and \(toolCallCount) tool calls.
                """)
        case .toolCalls:
            return String(localized: """
                The agent stopped because its tool-call budget ran out after \(toolCallCount) tool calls.
                """)
        case .toolsPerRound:
            return String(localized: """
                The agent stopped because its per-round tool-call budget ran out \
                after \(toolCallCount) tool calls in total.
                """)
        case .activeTime:
            return String(localized: """
                The agent stopped because its active-time budget ran out after \(toolCallCount) tool calls.
                """)
        }
    }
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

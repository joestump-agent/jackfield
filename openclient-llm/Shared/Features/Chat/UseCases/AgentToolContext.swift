//
//  AgentToolContext.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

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

    init(
        toolRegistry: ToolRegistry,
        additionalExecutionTime: Duration = .zero,
        loopBudget: AgentLoopBudget = .standard,
        maxOutputTokens: Int? = nil,
        isConfigurationCurrent: @escaping @MainActor @Sendable () -> Bool = { true },
        userQuestionResponder: (any UserQuestionResponding)? = nil
    ) {
        self.toolRegistry = toolRegistry
        self.additionalExecutionTime = additionalExecutionTime
        self.loopBudget = loopBudget
        self.maxOutputTokens = maxOutputTokens
        self.isConfigurationCurrent = isConfigurationCurrent
        self.userQuestionResponder = userQuestionResponder
    }
}

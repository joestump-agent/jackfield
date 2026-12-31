//
//  AgentStreamUseCase+Budget.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 05/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension AgentStreamUseCase {
    func reportBudgetExhaustion(
        _ resource: AgentLoopBudgetResource?,
        _ toolCallCount: Int,
        _ context: AgentLoopContext
    ) async {
        guard let resource else { return }
        await context.runway.reportExhaustion(resource, toolCallCount: toolCallCount)
    }

    func emitRunwayWarnings(
        iteration: Int,
        toolCallCount: Int,
        context: AgentLoopContext
    ) async {
        await context.runway.roundWarnings(
            roundsUsed: iteration,
            toolCallsUsed: toolCallCount,
            activeTimeRemaining: await context.timeoutController.remainingTime()
        )
    }

    /// The messages of one request. Runway notices join the leading system message, so the context budget charges
    /// them and servers that accept only a leading system message still take the request. A notice is advice: when it
    /// does not fit beside the latest turn, the request goes out without it instead of failing.
    func rebudgetedMessages(
        _ messages: [ChatMessage],
        notices: [String],
        contextWindowTokens: Int?,
        tools: [ToolDefinition]
    ) throws -> [ChatMessage] {
        if !notices.isEmpty, let noticed = try? rebudgetedMessages(
            appending(notices, to: messages), contextWindowTokens: contextWindowTokens, tools: tools
        ) {
            return noticed
        }
        return try rebudgetedMessages(messages, contextWindowTokens: contextWindowTokens, tools: tools)
    }

    private func appending(_ notices: [String], to messages: [ChatMessage]) -> [ChatMessage] {
        let text = notices.joined(separator: "\n\n")
        var request = messages
        if let index = request.firstIndex(where: { $0.role == .system }) {
            request[index].content += "\n\n" + text
        } else {
            request.insert(ChatMessage(role: .system, content: text), at: 0)
        }
        return request
    }

    private func rebudgetedMessages(
        _ messages: [ChatMessage],
        contextWindowTokens: Int?,
        tools: [ToolDefinition]
    ) throws -> [ChatMessage] {
        guard let contextWindowTokens, contextWindowTokens > 0 else { return messages }
        let systemPrompt = messages.first(where: { $0.role == .system })?.content ?? ""
        let conversation = messages.filter { $0.role != .system }
        let context = ContextWindowBuilder(checksTokenizedPrompt: repository.checksTokenizedPrompt).build(
            messages: conversation,
            systemPrompt: systemPrompt,
            summary: nil,
            model: LLMModel(id: "agent", maxInputTokens: contextWindowTokens),
            tools: tools
        )
        guard !context.isLatestTurnOverBudget else { throw ChatContextError.latestTurnExceedsContextWindow }
        if systemPrompt.isEmpty { return context.messages }
        return [ChatMessage(role: .system, content: systemPrompt)] + context.messages
    }
}

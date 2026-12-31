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
        _ context: AgentLoopContext,
        hasAnswer: Bool = false
    ) async {
        guard let resource else { return }
        await context.runway.reportExhaustion(resource, toolCallCount: toolCallCount, hasAnswer: hasAnswer)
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

    /// Requests one completion with the runway notices waiting for it. Returns the messages without the notices,
    /// because no later request carries them and they must not make the next tool round fold.
    func requestRound(
        _ conversation: AgentLoopConversation,
        tools: [ToolDefinition],
        context: AgentLoopContext
    ) async throws -> ([ChatMessage], AgentRoundResult) {
        let window = context.contextWindowTokens
        let messages = try rebudgetedMessages(conversation, contextWindowTokens: window, tools: tools)
        let notices = await context.runway.drainPendingWarnings()
        let noticed = noticedMessages(conversation, notices: notices, contextWindowTokens: window, tools: tools)
        let guided = MCPToolSearchTool.guidedMessages(noticed ?? messages, tools: tools)
        return (messages, try await request(context: context, messages: guided, tools: tools))
    }

    /// The messages of one request with its runway notices, or nil when there is none or it does not fit.
    ///
    /// Notices join the leading system message, so the context budget charges them and servers that accept only a
    /// leading system message still take the request. They join a copy, ahead of the running summary, so no later fold
    /// sees them. A notice is advice: without room beside the latest turn it is left out, and never folds the turn.
    func noticedMessages(
        _ conversation: AgentLoopConversation,
        notices: [String],
        contextWindowTokens: Int?,
        tools: [ToolDefinition]
    ) -> [ChatMessage]? {
        guard !notices.isEmpty else { return nil }
        var noticed = conversation
        noticed.messages = appending(notices, to: conversation.messages)
        return try? rebudgetedMessages(noticed, contextWindowTokens: contextWindowTokens, tools: tools)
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
}

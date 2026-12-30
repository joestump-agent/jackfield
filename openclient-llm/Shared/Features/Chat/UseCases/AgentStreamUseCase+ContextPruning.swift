//
//  AgentStreamUseCase+ContextPruning.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension AgentStreamUseCase {
    // MARK: - Properties

    /// Masks older tool results once estimated input reaches this fraction of the context window.
    static let maskingTriggerFraction = 0.75
    /// Number of most recent tool rounds whose results stay verbatim while a long turn is pruned.
    static let preservedRoundCount = 4
    /// Character bound for the tool-call arguments echoed inside a recovery stub.
    static let stubArgumentsCharacters = 120
    static let elidedResultPrefix = "[Tool result from "

    // MARK: - Pruning

    /// Prunes an in-loop conversation before the next completion request of a long turn.
    ///
    /// Tool results older than the last `preservedRoundCount` rounds become compact stubs once estimated
    /// input reaches `maskingTriggerFraction` of the context window, and while older messages fall outside
    /// the budget they fold into a running summary through the compaction use case. The system message and
    /// tool definitions pass through unchanged, so provider prompt caches stay warm.
    func prunedLoopContext(
        _ messages: [ChatMessage],
        contextWindowTokens: Int?,
        tools: [ToolDefinition],
        model: String,
        existingSummary: String?
    ) async throws -> (messages: [ChatMessage], summary: String?) {
        guard let contextWindowTokens, contextWindowTokens > 0 else { return (messages, existingSummary) }
        let systemMessage = messages.first(where: { $0.role == .system })
        let systemPrompt = systemMessage?.content ?? ""
        var conversation = messages.filter { $0.role != .system }
        let builder = ContextWindowBuilder(checksTokenizedPrompt: repository.checksTokenizedPrompt)
        let budgetModel = LLMModel(id: model, maxInputTokens: contextWindowTokens)

        if Double(builder.estimatedInputTokens(messages: conversation, systemPrompt: systemPrompt, tools: tools))
            >= Double(contextWindowTokens) * Self.maskingTriggerFraction {
            conversation = maskOldToolResults(in: conversation)
        }

        var summary = existingSummary
        var context = builder.build(
            messages: conversation,
            systemPrompt: systemPrompt,
            summary: summary,
            model: budgetModel,
            tools: tools
        )
        while !context.excludedMessages.isEmpty {
            guard let compacted = try await compactedConversation(
                conversation, systemPrompt: systemPrompt, model: budgetModel,
                tools: tools, summary: summary
            ) else { break }
            summary = compacted.summary
            guard let cursorIndex = conversation.firstIndex(where: { $0.id == compacted.cursorMessageId }) else {
                break
            }
            conversation = Array(conversation.dropFirst(cursorIndex + 1))
            context = builder.build(
                messages: conversation,
                systemPrompt: systemPrompt,
                summary: summary,
                model: budgetModel,
                tools: tools
            )
        }

        var pruned = conversation
        if let systemMessage {
            pruned.insert(systemMessage, at: 0)
        }
        return (pruned, summary)
    }

    func compactedConversation(
        _ conversation: [ChatMessage],
        systemPrompt: String,
        model: LLMModel,
        tools: [ToolDefinition],
        summary: String?
    ) async throws -> CompactedConversation? {
        let configuration = CompactionConfiguration(
            existingSummary: summary,
            summaryCursorMessageId: nil,
            model: model.id,
            contextWindowTokens: model.maxInputTokens ?? 0,
            maxOutputTokens: nil,
            systemPrompt: systemPrompt,
            tools: tools
        )
        let compactionUseCase = self.compactionUseCase ?? CompactConversationUseCase(repository: repository)
        return try await compactionUseCase.execute(messages: conversation, configuration: configuration)
    }

    /// Indices of the assistant messages that start a tool round, in transcript order.
    func toolRoundStarts(in messages: [ChatMessage]) -> [Int] {
        messages.indices.filter { messages[$0].role == .assistant && messages[$0].toolCalls?.isEmpty == false }
    }

    func isElidedToolResult(_ message: ChatMessage) -> Bool {
        message.role == .tool && message.content.hasPrefix(Self.elidedResultPrefix)
    }

    /// Replaces tool results from rounds older than the last `preservedRoundCount` rounds with a compact
    /// stub naming the call it replaces. Only past tool-result messages are rewritten, and masking an
    /// already-masked transcript leaves it unchanged.
    func maskOldToolResults(in messages: [ChatMessage]) -> [ChatMessage] {
        let roundStarts = toolRoundStarts(in: messages)
        guard roundStarts.count > Self.preservedRoundCount else { return messages }
        let preservedStart = roundStarts[roundStarts.count - Self.preservedRoundCount]
        var masked = messages
        for index in messages.startIndex..<preservedStart where messages[index].role == .tool {
            guard !isElidedToolResult(messages[index]) else { continue }
            masked[index] = stubbedToolResult(messages[index], in: messages)
        }
        return masked
    }

    func stubbedToolResult(_ message: ChatMessage, in messages: [ChatMessage]) -> ChatMessage {
        let name = message.toolName ?? "unknown"
        var stub = message
        if let arguments = shortArguments(forCallID: message.toolCallId, in: messages) {
            stub.content = """
            [Tool result from \(name) elided; call \(name) again with \(arguments) to recover]
            """
        } else {
            stub.content = """
            [Tool result from \(name) elided; call \(name) again to recover]
            """
        }
        return stub
    }

    func shortArguments(forCallID callID: String?, in messages: [ChatMessage]) -> String? {
        guard let callID,
              let call = messages.lazy.flatMap { $0.toolCalls ?? [] }.first(where: { $0.id == callID }) else {
            return nil
        }
        let flattened = call.function.arguments
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !flattened.isEmpty else { return nil }
        return String(flattened.prefix(Self.stubArgumentsCharacters))
    }

    /// Rebudgets the pruned conversation against the context window, folding the running summary
    /// into the effective system prompt. Throws when the latest complete user turn alone exceeds
    /// the budget.
    func rebudgetedMessages(
        _ messages: [ChatMessage],
        contextWindowTokens: Int?,
        tools: [ToolDefinition],
        summary: String? = nil
    ) throws -> [ChatMessage] {
        guard let contextWindowTokens, contextWindowTokens > 0 else { return messages }
        let systemPrompt = messages.first(where: { $0.role == .system })?.content ?? ""
        let conversation = messages.filter { $0.role != .system }
        let context = ContextWindowBuilder(checksTokenizedPrompt: repository.checksTokenizedPrompt).build(
            messages: conversation,
            systemPrompt: systemPrompt,
            summary: summary,
            model: LLMModel(id: "agent", maxInputTokens: contextWindowTokens),
            tools: tools
        )
        guard !context.isLatestTurnOverBudget else { throw ChatContextError.latestTurnExceedsContextWindow }
        guard !context.effectiveSystemPrompt.isEmpty else { return context.messages }
        return [ChatMessage(role: .system, content: context.effectiveSystemPrompt)] + context.messages
    }
}

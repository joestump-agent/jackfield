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
    /// Results up to this size stay verbatim: a stub saves nothing and would lose short facts such as IDs.
    static let unmaskedResultBytes = 500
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
            guard messages[index].content.utf8.count > Self.unmaskedResultBytes,
                  !isElidedToolResult(messages[index]) else { continue }
            masked[index] = stubbedToolResult(messages[index], in: messages[..<index])
        }
        return masked
    }

    /// Only a call that is safe to repeat is offered for recovery. Any other stub says that the call already
    /// ran, so that the model does not repeat its effect. MCP tools count as unsafe: their effects are unknown.
    func stubbedToolResult(_ message: ChatMessage, in earlierMessages: ArraySlice<ChatMessage>) -> ChatMessage {
        let name = message.toolName ?? "unknown"
        var stub = message
        guard name == MCPToolSearchTool.name || BuiltInTool(rawValue: name)?.canRepeatToRecoverResult == true else {
            stub.content = """
            \(Self.elidedResultPrefix)\(name) elided; the call already ran, do not repeat it to get its result]
            """
            return stub
        }
        let arguments = shortArguments(forCallID: message.toolCallId, in: earlierMessages).map { " with \($0)" } ?? ""
        stub.content = "\(Self.elidedResultPrefix)\(name) elided; call \(name) again\(arguments) to recover]"
        return stub
    }

    /// The nearest earlier call with the ID, because some servers reuse call IDs in later rounds.
    func shortArguments(forCallID callID: String?, in earlierMessages: ArraySlice<ChatMessage>) -> String? {
        guard let callID,
              let call = earlierMessages.reversed().lazy.flatMap({ $0.toolCalls ?? [] })
                .first(where: { $0.id == callID }) else {
            return nil
        }
        let flattened = call.function.arguments
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !flattened.isEmpty else { return nil }
        let short = flattened.prefix(Self.stubArgumentsCharacters)
        return short.count < flattened.count ? "\(short)…" : String(short)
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

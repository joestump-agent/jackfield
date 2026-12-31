//
//  AgentStreamUseCase+ContextPruning.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - AgentLoopConversation

/// The messages an agent loop still carries, and the running summary of what it folded out of them.
nonisolated struct AgentLoopConversation: Sendable {
    var messages: [ChatMessage]
    var summary: String?
}

// MARK: - AgentPruningLimits

nonisolated struct AgentPruningLimits: Sendable {
    let model: String
    let contextWindowTokens: Int?
    var maxOutputTokens: Int?
    var isConfigurationCurrent: @MainActor @Sendable () -> Bool = { true }
}

extension AgentLoopContext {
    nonisolated var pruningLimits: AgentPruningLimits {
        AgentPruningLimits(
            model: model,
            contextWindowTokens: contextWindowTokens,
            maxOutputTokens: maxOutputTokens,
            isConfigurationCurrent: isConfigurationCurrent
        )
    }
}

// MARK: - Pruning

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
        _ conversation: AgentLoopConversation,
        limits: AgentPruningLimits,
        tools: [ToolDefinition]
    ) async throws -> AgentLoopConversation {
        guard let contextWindowTokens = limits.contextWindowTokens, contextWindowTokens > 0 else { return conversation }
        let system = conversation.messages.filter { $0.role == .system }.prefix(1)
        let systemPrompt = system.first?.content ?? ""
        let builder = ContextWindowBuilder(checksTokenizedPrompt: repository.checksTokenizedPrompt)
        var pruned = conversation
        pruned.messages.removeAll { $0.role == .system }

        if Double(builder.estimatedInputTokens(messages: pruned.messages, systemPrompt: systemPrompt, tools: tools))
            >= Double(contextWindowTokens) * Self.maskingTriggerFraction {
            pruned.messages = maskOldToolResults(in: pruned.messages)
        }

        while true {
            let context = builder.build(
                messages: pruned.messages,
                systemPrompt: systemPrompt,
                summary: pruned.summary,
                model: LLMModel(id: limits.model, maxInputTokens: contextWindowTokens),
                tools: tools
            )
            // A latest turn that is over budget by itself keeps its messages, so rebudgeting reports it.
            guard !context.excludedMessages.isEmpty, !context.isLatestTurnOverBudget else { break }
            guard let compacted = try await summarize(
                pruned, retaining: nil, systemPrompt: systemPrompt, limits: limits, tools: tools
            ), let cursor = pruned.messages.firstIndex(where: { $0.id == compacted.cursorMessageId }) else {
                // Without a summary the turn goes on with the older turns dropped.
                pruned.messages = context.messages
                break
            }
            pruned = AgentLoopConversation(
                messages: Array(pruned.messages.dropFirst(cursor + 1)), summary: compacted.summary
            )
        }
        pruned.messages.insert(contentsOf: system, at: 0)
        return pruned
    }

    /// The input budget and the per-result limit for a round's tool results. A round that does not fit first
    /// folds the oldest part of the conversation into the running summary, so a long turn goes on.
    func toolResultRoom(
        for transcript: [ChatMessage],
        conversation: inout AgentLoopConversation,
        context: AgentRoundContext,
        tools: [ToolDefinition]
    ) async throws -> (budget: Int?, resultLimit: Int) {
        let limits = context.loop.pruningLimits
        var hasFolded = false
        while true {
            do {
                let requestMessages = hasFolded ? try rebudgetedMessages(
                    conversation, contextWindowTokens: limits.contextWindowTokens, tools: tools
                ) : context.requestMessages
                let budget = toolRoundBudget(
                    requestMessages: requestMessages, promptTokens: hasFolded ? nil : context.promptTokens,
                    contextWindowTokens: limits.contextWindowTokens, tools: tools
                )
                return (budget, try toolResultCharacterLimit(
                    budget: budget, transcript: transcript, tools: tools, resultCount: transcript.count - 1
                ))
            } catch ChatContextError.latestTurnExceedsContextWindow {
                guard let folded = try await foldedConversation(
                    conversation, pending: transcript, limits: limits, tools: tools
                ) else { throw ChatContextError.latestTurnExceedsContextWindow }
                conversation = folded
                hasFolded = true
            }
        }
    }

    /// Folds everything before the latest rounds into the running summary. The latest user message and the
    /// last rounds, counting the `pending` one, stay verbatim. Returns nil when nothing is left to fold.
    func foldedConversation(
        _ conversation: AgentLoopConversation,
        pending: [ChatMessage],
        limits: AgentPruningLimits,
        tools: [ToolDefinition]
    ) async throws -> AgentLoopConversation? {
        let system = conversation.messages.filter { $0.role == .system }.prefix(1)
        let messages = conversation.messages.filter { $0.role != .system }
        guard let userIndex = messages.lastIndex(where: { $0.role == .user }) else { return nil }
        let rounds = toolRoundStarts(in: messages).filter { $0 > userIndex }
        let keptRounds = Self.preservedRoundCount - 1
        let keptStart = rounds.count > keptRounds ? rounds[rounds.count - keptRounds] : userIndex
        let request = keptStart > userIndex ? [messages[userIndex]] : []
        let source = Array(messages[..<keptStart])
        guard !source.isEmpty, let compacted = try await summarize(
            AgentLoopConversation(messages: source, summary: conversation.summary),
            retaining: request + messages[keptStart...] + pending,
            systemPrompt: system.first?.content ?? "", limits: limits, tools: tools
        ), let cursor = source.firstIndex(where: { $0.id == compacted.cursorMessageId }),
              cursor != userIndex else { return nil }
        let remaining = (cursor > userIndex ? request : []) + messages[(cursor + 1)...]
        return AgentLoopConversation(messages: system + remaining, summary: compacted.summary)
    }

    /// Asks the compaction use case for a summary. A failed summary returns nil rather than ending the turn.
    func summarize(
        _ conversation: AgentLoopConversation,
        retaining retainedMessages: [ChatMessage]?,
        systemPrompt: String,
        limits: AgentPruningLimits,
        tools: [ToolDefinition]
    ) async throws -> CompactedConversation? {
        guard let compactionUseCase else { return nil }
        try checkPruningIsCurrent(limits)
        var compacted: CompactedConversation?
        do {
            compacted = try await compactionUseCase.execute(
                messages: conversation.messages,
                configuration: CompactionConfiguration(
                    existingSummary: conversation.summary,
                    summaryCursorMessageId: nil,
                    model: limits.model,
                    contextWindowTokens: limits.contextWindowTokens,
                    maxOutputTokens: limits.maxOutputTokens,
                    systemPrompt: systemPrompt,
                    tools: tools,
                    retainedMessages: retainedMessages
                )
            )
        } catch {
            LogManager.warning("agentLoop mid-turn compaction failed: \(error.localizedDescription)")
        }
        try checkPruningIsCurrent(limits)
        return compacted
    }

    private func checkPruningIsCurrent(_ limits: AgentPruningLimits) throws {
        try Task.checkCancellation()
        guard limits.isConfigurationCurrent() else { throw AgentStreamError.configurationChanged }
    }

    // MARK: - Masking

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
        _ conversation: AgentLoopConversation,
        contextWindowTokens: Int?,
        tools: [ToolDefinition]
    ) throws -> [ChatMessage] {
        let messages = conversation.messages
        guard let contextWindowTokens, contextWindowTokens > 0 else { return messages }
        let systemPrompt = messages.first(where: { $0.role == .system })?.content ?? ""
        let context = ContextWindowBuilder(checksTokenizedPrompt: repository.checksTokenizedPrompt).build(
            messages: messages.filter { $0.role != .system },
            systemPrompt: systemPrompt,
            summary: conversation.summary,
            model: LLMModel(id: "agent", maxInputTokens: contextWindowTokens),
            tools: tools
        )
        guard !context.isLatestTurnOverBudget else { throw ChatContextError.latestTurnExceedsContextWindow }
        guard !context.effectiveSystemPrompt.isEmpty else { return context.messages }
        return [ChatMessage(role: .system, content: context.effectiveSystemPrompt)] + context.messages
    }
}

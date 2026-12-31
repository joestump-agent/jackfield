//
//  AgentStreamUseCase+ToolResults.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension AgentStreamUseCase {
    /// Per-result cap for a turn that does not advertise the coding tools. Coding turns get a
    /// larger slice because `read` and `bash` format results up to
    /// `DesktopCodingTools.resultCharacterLimit` on their own.
    private static let standardToolResultCharacters = 12_000
    private static let codingToolResultCharacters = 36_000

    static func maximumToolResultCharacters(codingToolsSupported: Bool) -> Int {
        codingToolsSupported ? codingToolResultCharacters : standardToolResultCharacters
    }

    func toolRoundBudget(
        requestMessages: [ChatMessage], promptTokens: Int?, contextWindowTokens: Int?, tools: [ToolDefinition]
    ) -> Int? {
        guard let contextWindowTokens, contextWindowTokens > 0 else { return nil }
        let systemPrompt = requestMessages.first(where: { $0.role == .system })?.content ?? ""
        let messages = requestMessages.filter { $0.role != .system }
        let builder = ContextWindowBuilder()
        var input = builder.estimatedInputTokens(messages: messages, systemPrompt: systemPrompt)
        if repository.checksTokenizedPrompt, let promptTokens, promptTokens > 0 {
            // The measured prompt already included direct tools. Charge them once with the next transcript.
            let direct = builder.estimatedInputTokens(messages: [], systemPrompt: "", tools: tools)
            input = min(input, max(0, promptTokens - direct))
        }
        return builder.usableInputTokens(for: contextWindowTokens) - input
    }

    func toolResultCharacterLimit(
        budget: Int?, transcript: [ChatMessage], tools: [ToolDefinition], resultCount: Int
    ) throws -> Int {
        let cap = Self.maximumToolResultCharacters(codingToolsSupported: DesktopCodingTools.isSupported)
        guard let budget else { return cap }
        let remaining = budget - ContextWindowBuilder().estimatedInputTokens(
            messages: transcript, systemPrompt: "", tools: tools
        )
        guard remaining >= 0 else { throw ChatContextError.latestTurnExceedsContextWindow }
        let tokensPerResult = remaining / max(1, resultCount)
        return min(tokensPerResult, cap / 3) * 3
    }

    func transcriptAssistantMessage(
        for message: ChatCompletionResponse.Message,
        toolCalls: [ToolCall]
    ) -> ChatMessage {
        ChatMessage(
            role: .assistant,
            content: message.content ?? "",
            reasoningContent: message.reasoningContent.flatMap { $0.isEmpty ? nil : $0 },
            toolCalls: toolCalls
        )
    }

    /// The saved selection for the first request of a turn, in wire order. The turn's messages were compacted
    /// against the direct tools only, so saved schemas may use just the room those leave.
    func savedMCPTools(messages: [ChatMessage], context: AgentLoopContext) async -> [String] {
        let saved = await context.loadedMCPToolStore.loadedTools(for: context.mcpConversationKey)
        let available = toolRoundBudget(
            requestMessages: messages, promptTokens: nil, contextWindowTokens: context.contextWindowTokens, tools: []
        )
        let recent = await context.loadedMCPToolStore.recentTools(for: context.mcpConversationKey)
        let fitting = fittingMCPTools(recent, available: available, context: context)
        return saved.filter { fitting.contains($0) }
    }

    func selectMCPTools(
        _ results: [ToolCallResult], previous: [String], context: AgentLoopContext,
        transcript: [ChatMessage], budget: Int?
    ) async -> [String] {
        let candidates = interleavedMCPCandidates(from: results)
        let available = budget.map {
            $0 - ContextWindowBuilder().estimatedInputTokens(messages: transcript, systemPrompt: "")
        }
        let store = context.loadedMCPToolStore
        await store.markUsed(results.map(\.toolName), for: context.mcpConversationKey)
        let recent = await store.recentTools(for: context.mcpConversationKey).filter { previous.contains($0) }
        // Admit new matches first, then the most recently used older choices. Survivors keep their wire order.
        let selected = fittingMCPTools(candidates + recent, available: available, context: context)
        let matches = candidates.filter { selected.contains($0) }
        return await store.update(
            selected: previous.filter { selected.contains($0) } + matches.filter { !previous.contains($0) },
            used: matches.reversed(), for: context.mcpConversationKey
        )
    }

    private func interleavedMCPCandidates(from results: [ToolCallResult]) -> [String] {
        let searches = results.map(\.executionResult.mcpMatches).filter { !$0.isEmpty }
        // Interleave parallel searches so one broad query cannot consume all available slots.
        var candidates: [String] = []
        var seen = Set<String>()
        for rank in 0..<(searches.map(\.count).max() ?? 0) {
            for matches in searches where rank < matches.count {
                let name = matches[rank]
                if seen.insert(name).inserted { candidates.append(name) }
            }
        }
        return candidates
    }

    /// The first names, up to the store's capacity, that are available and fit beside the direct tools.
    private func fittingMCPTools(_ names: [String], available: Int?, context: AgentLoopContext) -> [String] {
        let builder = ContextWindowBuilder()
        var definitions = context.toolRegistry.definitions
        var fitting: [String] = []
        for name in names where !fitting.contains(name) {
            guard fitting.count < MCPLoadedToolStore.capacity else { break }
            guard let tool = context.toolRegistry.mcpDefinition(named: name) else { continue }
            if let available, builder.estimatedInputTokens(
                messages: [], systemPrompt: "", tools: definitions + [tool]
            ) > available { continue }
            definitions.append(tool)
            fitting.append(name)
        }
        return fitting
    }

    func updateSearchResults(
        in transcript: inout [ChatMessage], results: [ToolCallResult], loaded: [String], maximumBytes: Int
    ) {
        let names = Set(loaded)
        for (index, result) in results.enumerated() where !result.executionResult.mcpMatches.isEmpty {
            if names.isDisjoint(with: result.executionResult.mcpMatches) {
                transcript[index + 1].content = utf8Prefix("No matches fit this request.", maximumBytes: maximumBytes)
            }
        }
    }

    func boundedToolResult(_ result: ToolCallResult, maximumCharacters: Int) -> ToolCallResult {
        let text = result.executionResult.text
        // A match list may take half its slice, so the schemas it announces still fit the next request.
        let maximumCharacters = result.toolName == MCPToolSearchTool.name ? maximumCharacters / 2 : maximumCharacters
        let bounded: String
        if result.toolName.hasPrefix("mcp_") || result.toolName == BuiltInTool.analyzeImages.rawValue {
            bounded = MCPDisplayText.wrappedToolResultForModel(text, maximumBytes: maximumCharacters)
        } else {
            guard text.utf8.count > maximumCharacters else { return result }
            let marker = "\n[Tool result truncated]"
            let suffix = maximumCharacters >= marker.utf8.count ? marker : ""
            let budget = max(0, maximumCharacters) - marker.utf8.count
            bounded = lineBoundedToolText(text, budget: budget, suffix: suffix)
        }
        return ToolCallResult(
            toolCallId: result.toolCallId,
            toolName: result.toolName,
            executionResult: result.executionResult.withText(bounded)
        )
    }

    /// Cuts oversized tool output on line boundaries and keeps the tool's own tail: the `read`
    /// footer (`[... N more lines ...]`) and the tail `bash` keeps after its
    /// `[... N characters truncated ...]` marker, so a truncation never eats them. Whole lines are
    /// kept while they fit; when room is left over, the next line is finished without splitting a
    /// character.
    func lineBoundedToolText(_ text: String, budget: Int, suffix: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var tail: [String] = []
        if let gap = lines.lastIndex(where: { $0.hasPrefix("[... ") && $0.contains("characters truncated") }) {
            tail = Array(lines[gap...])
            lines.removeSubrange(gap...)
        } else if let footer = lines.lastIndex(where: { $0.hasPrefix("[... ") && $0.hasSuffix("more lines ...]") }) {
            tail = [lines[footer]]
            lines.removeLast()
        }
        let tailText = tail.joined(separator: "\n")
        // Reserve the tool's own tail so it always survives the cut.
        let headBudget = budget - (tail.isEmpty ? 0 : tailText.utf8.count + 1)
        var kept: [String] = []
        var used = 0
        for line in lines {
            let cost = line.utf8.count + (kept.isEmpty ? 0 : 1)
            guard used + cost <= headBudget else { break }
            kept.append(line)
            used += cost
        }
        var body = kept.joined(separator: "\n")
        if kept.count < lines.count {
            let remaining = headBudget - used - (kept.isEmpty ? 0 : 1)
            if remaining > 0 {
                body += (body.isEmpty ? "" : "\n") + utf8Prefix(lines[kept.count], maximumBytes: remaining)
            }
        }
        if !tail.isEmpty {
            body += (body.isEmpty ? "" : "\n") + tailText
        }
        return body + suffix
    }

    func utf8Prefix(_ text: String, maximumBytes: Int) -> String {
        var result = ""
        var byteCount = 0
        for character in text {
            let bytes = String(character).utf8.count
            guard byteCount + bytes <= maximumBytes else { break }
            result.append(character)
            byteCount += bytes
        }
        return result
    }
}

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
    private static let maximumToolResultCharacters = 12_000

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
        guard let budget else { return Self.maximumToolResultCharacters }
        let remaining = budget - ContextWindowBuilder().estimatedInputTokens(
            messages: transcript, systemPrompt: "", tools: tools
        )
        guard remaining >= 0 else { throw ChatContextError.latestTurnExceedsContextWindow }
        let tokensPerResult = remaining / max(1, resultCount)
        return min(tokensPerResult, Self.maximumToolResultCharacters / 3) * 3
    }

    func selectMCPTools(
        _ results: [ToolCallResult], previous: [String], context: AgentLoopContext,
        transcript: [ChatMessage], budget: Int?
    ) async -> [String] {
        let candidates = interleavedMCPCandidates(from: results)
        let builder = ContextWindowBuilder()
        let available = budget.map { $0 - builder.estimatedInputTokens(messages: transcript, systemPrompt: "") }
        var definitions = context.toolRegistry.definitions
        var selected: [String] = []
        // Admit new matches first, then retain older choices. The store evicts by recency without reordering survivors.
        for name in candidates.prefix(MCPLoadedToolStore.capacity) {
            admitMCPTool(
                name, definitions: &definitions, selected: &selected, available: available, context: context
            )
        }
        for name in previous where !selected.contains(name) {
            admitMCPTool(
                name, definitions: &definitions, selected: &selected, available: available, context: context
            )
        }
        let stableSelection = previous.filter { selected.contains($0) }
            + selected.filter { !previous.contains($0) }
        let used = candidates + results.map(\.toolName)
        var loaded = await context.loadedMCPToolStore.update(
            selected: stableSelection, used: used, for: context.mcpConversationKey
        )
        if let available {
            let fitting = fittingMCPTools(
                loaded, definitions: context.toolRegistry.definitions, builder: builder, available: available,
                context: context
            )
            if fitting.count != loaded.count {
                loaded = await context.loadedMCPToolStore.update(
                    selected: fitting, used: [], for: context.mcpConversationKey
                )
            }
        }
        return loaded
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

    private func admitMCPTool(
        _ name: String, definitions: inout [ToolDefinition], selected: inout [String],
        available: Int?, context: AgentLoopContext
    ) {
        guard !selected.contains(name), let tool = context.toolRegistry.mcpDefinition(named: name) else { return }
        let builder = ContextWindowBuilder()
        if let available, builder.estimatedInputTokens(
            messages: [], systemPrompt: "", tools: definitions + [tool]
        ) > available { return }
        definitions.append(tool)
        selected.append(name)
    }

    private func fittingMCPTools(
        _ names: [String], definitions: [ToolDefinition], builder: ContextWindowBuilder, available: Int,
        context: AgentLoopContext
    ) -> [String] {
        var fitting: [String] = []
        var fittingDefinitions = definitions
        for name in names {
            guard let tool = context.toolRegistry.mcpDefinition(named: name) else { continue }
            let candidate = fittingDefinitions + [tool]
            guard builder.estimatedInputTokens(messages: [], systemPrompt: "", tools: candidate) <= available else {
                continue
            }
            fitting.append(name)
            fittingDefinitions = candidate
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
        let bounded: String
        if result.toolName.hasPrefix("mcp_") || result.toolName == BuiltInTool.analyzeImages.rawValue {
            bounded = MCPDisplayText.wrappedToolResultForModel(text, maximumBytes: maximumCharacters)
        } else {
            guard text.utf8.count > maximumCharacters else { return result }
            let marker = "\n[Tool result truncated]"
            let suffix = maximumCharacters >= marker.utf8.count ? marker : ""
            bounded = utf8Prefix(text, maximumBytes: max(0, maximumCharacters) - marker.utf8.count) + suffix
        }
        return ToolCallResult(
            toolCallId: result.toolCallId,
            toolName: result.toolName,
            executionResult: result.executionResult.withText(bounded)
        )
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

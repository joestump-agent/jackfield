//
//  ChatRepository+Skills.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Progressive skill disclosure

extension ChatRepository {
    /// The container for a request that offers `tools`. A model that can call `read_skill` loads
    /// prompt-only skills on demand, so only LiteLLM server-side sandbox skills ride on the
    /// container. Without that tool the server has to supply every enabled skill.
    func skillContainer(advertising tools: [ToolDefinition]?) -> SkillContainer? {
        guard Self.advertisesReadSkill(tools) else { return skillContainer }
        let sandboxSkillIds = enabledSkillIds.filter { $0.hasPrefix(SkillIdPrefixes.serverSideSandbox) }
        return sandboxSkillIds.isEmpty ? nil : SkillContainer(skillIds: sandboxSkillIds)
    }

    /// Builds the completion messages and, when the request offers `read_skill`, appends the compact
    /// prompt-only skill section to the system prompt: names and descriptions, never SKILL.md text.
    func makeCompletionMessages(
        from messages: [ChatMessage], advertising tools: [ToolDefinition]?
    ) async throws -> [ChatCompletionMessage] {
        var completionMessages = try await makeCompletionMessages(from: messages)
        guard Self.advertisesReadSkill(tools), let section = await promptSkillSection() else {
            return completionMessages
        }
        if let index = completionMessages.lastIndex(where: { $0.role == "system" }) {
            completionMessages[index] = appendingSkillSection(section, to: completionMessages[index])
        } else {
            completionMessages.insert(ChatCompletionMessage(role: "system", content: .text(section)), at: 0)
        }
        return completionMessages
    }
}

// MARK: - Private

private extension ChatRepository {
    static func advertisesReadSkill(_ tools: [ToolDefinition]?) -> Bool {
        tools?.contains { $0.function.name == ReadSkillTool.name } == true
    }

    /// The compact system-prompt section for the enabled prompt-only skills: one line per skill
    /// with its name, description, and how to read its body. Returns nil when no prompt-only
    /// skill is enabled. Names and descriptions come from the server skill catalog through the
    /// existing `GET /v1/skills` path; ids missing from the catalog fall back to their id.
    func promptSkillSection() async -> String? {
        let promptOnlyIds = enabledSkillIds.filter { !$0.hasPrefix(SkillIdPrefixes.serverSideSandbox) }
        guard !promptOnlyIds.isEmpty else { return nil }
        let catalog: [SkillInfo]
        if let cached = await skillCatalogCache.cached(for: promptOnlyIds) {
            catalog = cached
        } else {
            catalog = await fetchSkillCatalog()
            await skillCatalogCache.store(catalog, for: promptOnlyIds)
        }
        let skills = promptOnlyIds.map { id in
            catalog.first { $0.id == id } ?? SkillInfo(
                id: id, displayTitle: nil, description: nil, latestVersion: nil, source: nil,
                type: nil, createdAt: nil, updatedAt: nil, searchScore: nil
            )
        }
        return SkillPromptSection.make(skills: skills)
    }

    /// Resolves the server skill catalog with the same pagination the skills discovery uses:
    /// pages of 100, cursor-based, bounded, stopping as soon as a page stops reporting more.
    func fetchSkillCatalog() async -> [SkillInfo] {
        var skills: [SkillInfo] = []
        var seenIds = Set<String>()
        var afterId: String?
        for _ in 0..<10 {
            guard let response = try? await apiClient.listSkills(limit: 100, afterId: afterId, beforeId: nil) else {
                break
            }
            for skill in response.data where seenIds.insert(skill.id).inserted {
                skills.append(skill)
            }
            guard response.hasMore, let lastId = response.lastId, lastId != afterId else { break }
            afterId = lastId
        }
        return skills
    }

    /// Appends the skill section to a system message, preserving everything else in it.
    func appendingSkillSection(_ section: String, to message: ChatCompletionMessage) -> ChatCompletionMessage {
        switch message.content {
        case .text(let text):
            return ChatCompletionMessage(
                role: message.role,
                content: .text(text.isEmpty ? section : text + "\n\n" + section),
                toolCallId: message.toolCallId,
                toolCalls: message.toolCalls,
                name: message.name
            )
        case .multimodal(let parts):
            return ChatCompletionMessage(
                role: message.role,
                content: .multimodal(parts + [.text(section)]),
                toolCallId: message.toolCallId,
                toolCalls: message.toolCalls,
                name: message.name
            )
        case .none:
            return ChatCompletionMessage(
                role: message.role,
                content: .text(section),
                toolCallId: message.toolCallId,
                toolCalls: message.toolCalls,
                name: message.name
            )
        }
    }
}

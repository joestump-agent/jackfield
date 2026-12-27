//
//  CustomizationStarterPoolService.swift
//  openclient-llm
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization Starter Pool Service
//
// Manages the cached per-context starter pool: synchronous four-starter random selection,
// staleness and exhaustion checks against the 7-day interval, background regeneration with
// bounded agent-card and transcript context, static starters before the first pool, and no
// starters when customization is off.
//
// @joestump 12/22/2026 - Added for issue #260 session starters caching.

protocol CustomizationStarterPoolServiceProtocol: Sendable {
    func starters(count: Int, for context: CustomizationStarterContext) -> [ConversationStarter]
    func isStaleOrMissing(for context: CustomizationStarterContext) -> Bool
    func regenerateIfNeeded(for context: CustomizationStarterContext) async throws -> [ConversationStarter]?
    func regenerate(for context: CustomizationStarterContext, force: Bool) async throws -> [ConversationStarter]?
}

struct CustomizationStarterPoolService: CustomizationStarterPoolServiceProtocol {
    // MARK: - Properties

    static let defaultRegenerationInterval: TimeInterval = 7 * 86_400

    private let generator: CustomizationGeneratorProtocol
    private let poolStore: CustomizationStarterPoolStoreProtocol
    private let staticManager: ConversationStartersManagerProtocol
    private let settingsManager: SettingsManagerProtocol
    private let conversationRepository: ConversationRepositoryProtocol
    private let listAgents: @Sendable () async -> [A2AAgentRecord]
    private let now: @Sendable () -> Date
    private let regenerationInterval: TimeInterval

    // MARK: - Init

    init(
        generator: CustomizationGeneratorProtocol = CustomizationGenerator(),
        poolStore: CustomizationStarterPoolStoreProtocol = CustomizationStarterPoolStore.shared,
        staticManager: ConversationStartersManagerProtocol = ConversationStartersManager(),
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        conversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        a2aAgentStore: A2AAgentStoreProtocol = A2AAgentStore.shared,
        now: @escaping @Sendable () -> Date = { Date() },
        regenerationInterval: TimeInterval = defaultRegenerationInterval
    ) {
        self.generator = generator
        self.poolStore = poolStore
        self.staticManager = staticManager
        self.settingsManager = settingsManager
        self.conversationRepository = conversationRepository
        self.listAgents = { await MainActor.run { a2aAgentStore.listAgents() } }
        self.now = now
        self.regenerationInterval = regenerationInterval
    }

    init(
        generator: CustomizationGeneratorProtocol,
        poolStore: CustomizationStarterPoolStoreProtocol,
        staticManager: ConversationStartersManagerProtocol = ConversationStartersManager(),
        settingsManager: SettingsManagerProtocol,
        conversationRepository: ConversationRepositoryProtocol,
        listAgents: @escaping @Sendable () async -> [A2AAgentRecord],
        now: @escaping @Sendable () -> Date = { Date() },
        regenerationInterval: TimeInterval = defaultRegenerationInterval
    ) {
        self.generator = generator
        self.poolStore = poolStore
        self.staticManager = staticManager
        self.settingsManager = settingsManager
        self.conversationRepository = conversationRepository
        self.listAgents = listAgents
        self.now = now
        self.regenerationInterval = regenerationInterval
    }

    // MARK: - Public

    func starters(count: Int, for context: CustomizationStarterContext) -> [ConversationStarter] {
        guard settingsManager.getSelectedCustomizationModelId() != nil else {
            return []
        }

        guard let pool = poolStore.pool(for: context), pool.starters.count >= 4 else {
            return staticManager.randomStarters(count: count)
        }

        var seen = Set<String>()
        var picked: [ConversationStarter] = []
        for starter in pool.starters.shuffled() {
            let key = starter.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            picked.append(ConversationStarter(icon: starter.icon, text: starter.text))
            if picked.count == count { break }
        }

        guard picked.count >= 4 else {
            return staticManager.randomStarters(count: count)
        }

        return picked
    }

    func isStaleOrMissing(for context: CustomizationStarterContext) -> Bool {
        guard settingsManager.getSelectedCustomizationModelId() != nil else {
            return false
        }

        guard let pool = poolStore.pool(for: context) else {
            return true
        }

        guard pool.starters.count >= 4 else {
            return true
        }

        let age = now().timeIntervalSince(pool.generatedAt)
        return age > regenerationInterval
    }

    func regenerateIfNeeded(for context: CustomizationStarterContext) async throws -> [ConversationStarter]? {
        guard isStaleOrMissing(for: context) else { return nil }
        return try await regenerate(for: context, force: true)
    }

    func regenerate(
        for context: CustomizationStarterContext,
        force: Bool = false
    ) async throws -> [ConversationStarter]? {
        guard settingsManager.getSelectedCustomizationModelId() != nil else { return nil }
        guard force || isStaleOrMissing(for: context) else { return nil }

        let agentContext: String?
        let summaries: [String]

        switch context {
        case .agent(let agentID):
            let agents = await listAgents()
            let agent = agents.first { $0.id == agentID }
            agentContext = agent.map { CustomizationPrompt.agentCardContext(from: $0) }
            summaries = await recentSummaries(forAgent: agentID)
        case .model:
            agentContext = nil
            summaries = await recentSummariesForModel()
        }

        guard let generatedPool = try await generator.generateStarterPool(
            agentContext: agentContext,
            recentConversationSummaries: summaries
        ) else {
            return nil
        }

        try poolStore.savePool(for: context, starters: generatedPool.starters, generatedAt: now())

        guard poolStore.pool(for: context) != nil else { return nil }
        return starters(count: 4, for: context)
    }

    // MARK: - Private

    private func recentSummariesForModel() async -> [String] {
        guard let conversations = try? await conversationRepository.loadLocal() else { return [] }
        let bindings = (try? await conversationRepository.loadAgentBindings()) ?? []
        let boundIDs = Set(bindings.map(\.conversationId))
        let modelConversations = conversations
            .filter { !$0.isAgentChat && !boundIDs.contains($0.id) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(10)
        return modelConversations.map { summary(for: $0) }
    }

    private func recentSummaries(forAgent agentID: String) async -> [String] {
        guard let conversations = try? await conversationRepository.loadLocal() else { return [] }
        let bindings = (try? await conversationRepository.loadAgentBindings()) ?? []
        let boundIDs = Set(bindings.filter { $0.agentID == agentID }.map(\.conversationId))
        let agentConversations = conversations
            .filter { $0.agentID == agentID || boundIDs.contains($0.id) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(10)
        return agentConversations.map { summary(for: $0) }
    }

    private func summary(for conversation: Conversation) -> String {
        let title = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = conversation.messages.first { message in
            (message.role == .user || message.role == .assistant) &&
            (message.toolCalls?.isEmpty ?? true) &&
            !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if let excerpt = visible?.content.trimmingCharacters(in: .whitespacesAndNewlines) {
            let single = CustomizationJSON.singleLine(excerpt)
            let snippet = String(single.prefix(160))
            return "\(title): \(snippet)"
        }
        return title
    }
}

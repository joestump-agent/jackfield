//
//  CustomizationGenerator.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization Generator
//
// The bounded, failure-tolerant call behind every customization run: one non-streaming chat
// completion through the chat repository's ordinary boundary, with the selected customization
// model, no tools and no transcript. It creates no conversation or message, posts no
// notification and adds nothing to memory. A failure, timeout or unparseable answer changes
// nothing and raises no alert; cancellation is control flow.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

protocol CustomizationGeneratorProtocol: Sendable {
    /// Generates conversation metadata with the selected customization model.
    ///
    /// Returns nil when customization is off — no model is selected — or when the answer holds
    /// no usable metadata. Repository failures and the timeout throw; cancellation propagates
    /// as cancellation.
    func generateMetadata(
        targetContext: String,
        existingTagNames: [String],
        existingProjectNames: [String],
        transcriptExcerpt: String
    ) async throws -> CustomizationMetadata?

    /// Generates a session-starter pool with the selected customization model.
    ///
    /// Returns nil when customization is off — no model is selected — or when the answer holds
    /// no usable starters. Repository failures and the timeout throw; cancellation propagates
    /// as cancellation.
    func generateStarterPool(
        agentContext: String?,
        recentConversationSummaries: [String]
    ) async throws -> CustomizationStarterPool?
}

nonisolated enum CustomizationGeneratorError: LocalizedError, Sendable, Equatable {
    case timedOut

    var errorDescription: String? {
        switch self {
        case .timedOut:
            String(localized: "The customization model timed out before answering.")
        }
    }
}

struct CustomizationGenerator: CustomizationGeneratorProtocol {
    // MARK: - Properties

    private let repository: ChatRepositoryProtocol
    private let settingsManager: SettingsManagerProtocol
    private let timeoutInterval: TimeInterval

    // MARK: - Init

    init(
        repository: ChatRepositoryProtocol = ChatRepository(),
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        timeoutInterval: TimeInterval = 20
    ) {
        self.repository = repository
        self.settingsManager = settingsManager
        self.timeoutInterval = timeoutInterval
    }

    // MARK: - Public

    func generateMetadata(
        targetContext: String,
        existingTagNames: [String],
        existingProjectNames: [String],
        transcriptExcerpt: String
    ) async throws -> CustomizationMetadata? {
        guard let modelId = settingsManager.getSelectedCustomizationModelId() else { return nil }
        let messages = [
            ChatMessage(role: .system, content: CustomizationPrompt.metadataSystemPrompt()),
            ChatMessage(
                role: .user,
                content: CustomizationPrompt.metadataUserPrompt(
                    targetContext: targetContext,
                    existingTagNames: existingTagNames,
                    existingProjectNames: existingProjectNames,
                    transcriptExcerpt: transcriptExcerpt
                )
            ),
        ]
        let answer = try await sendCompletion(
            messages: messages,
            model: modelId,
            parameters: ModelParameters(maxTokens: CustomizationPrompt.metadataMaxOutputTokens)
        )
        return CustomizationMetadata.parse(from: answer)
    }

    func generateStarterPool(
        agentContext: String?,
        recentConversationSummaries: [String]
    ) async throws -> CustomizationStarterPool? {
        guard let modelId = settingsManager.getSelectedCustomizationModelId() else { return nil }
        let messages = [
            ChatMessage(role: .system, content: CustomizationPrompt.starterPoolSystemPrompt()),
            ChatMessage(
                role: .user,
                content: CustomizationPrompt.starterPoolUserPrompt(
                    agentContext: agentContext,
                    recentConversationSummaries: recentConversationSummaries
                )
            ),
        ]
        let answer = try await sendCompletion(
            messages: messages,
            model: modelId,
            parameters: ModelParameters(maxTokens: CustomizationPrompt.starterPoolMaxOutputTokens)
        )
        return CustomizationStarterPool.parse(from: answer)
    }
}

// MARK: - Private

private extension CustomizationGenerator {
    /// One non-streaming completion, raced against the timeout. The first leg to finish wins:
    /// the answer, or the timeout. Cancelling the loser keeps the group from waiting out the
    /// other leg. Cancellation propagates as cancellation.
    func sendCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                let (content, _) = try await self.repository.sendMessage(
                    messages: messages, model: model, parameters: parameters
                )
                return content
            }
            group.addTask {
                try await Task.sleep(for: .seconds(self.timeoutInterval))
                throw CustomizationGeneratorError.timedOut
            }
            defer { group.cancelAll() }
            guard let answer = try await group.next() else {
                throw CustomizationGeneratorError.timedOut
            }
            try Task.checkCancellation()
            return answer
        }
    }
}

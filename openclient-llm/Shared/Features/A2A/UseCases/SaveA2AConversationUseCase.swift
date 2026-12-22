//
//  SaveA2AConversationUseCase.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - SaveA2AConversationError

nonisolated enum SaveA2AConversationError: LocalizedError {
    case invalidAgentTarget
    case taskBelongsToAnotherContext

    var errorDescription: String? {
        switch self {
        case .invalidAgentTarget:
            String(localized: "This conversation does not name an A2A agent.")
        case .taskBelongsToAnotherContext:
            String(localized: "This task belongs to a different agent context.")
        }
    }
}

// MARK: - SaveA2AConversationUseCase

/// Persists an A2A conversation and, once an answer names its context, the independent context
/// binding. The caller owns turn streaming and message mapping; this use case owns the persistence
/// boundary so a new chat never invents a context id before the agent supplies one.
struct SaveA2AConversationUseCase: Sendable {
    private let repository: ConversationRepositoryProtocol
    private let saveConversationUseCase: SaveConversationUseCaseProtocol
    /// Reads the saved agent's card URL, so the binding names the card another device can use to
    /// find the same agent.
    private let cardURLForAgent: @Sendable (String) async -> String?

    init(
        repository: ConversationRepositoryProtocol = ConversationRepository(),
        saveConversationUseCase: SaveConversationUseCaseProtocol? = nil,
        cardURLForAgent: @escaping @Sendable (String) async -> String? = { agentID in
            await MainActor.run {
                A2AAgentStore.shared.listAgents().record(named: agentID)?.cardURL
            }
        }
    ) {
        self.repository = repository
        self.saveConversationUseCase = saveConversationUseCase
            ?? SaveConversationUseCase(repository: repository)
        self.cardURLForAgent = cardURLForAgent
    }

    @discardableResult
    func execute(
        _ conversation: Conversation,
        expectedBase: Conversation? = nil,
        task: A2ATask? = nil
    ) async throws -> Conversation {
        guard conversation.isA2AChat, let agentID = conversation.a2aAgentID else {
            throw SaveA2AConversationError.invalidAgentTarget
        }
        if let binding = try? await repository.loadAgentBindings().first(where: {
            $0.conversationId == conversation.id && $0.contextID != nil
        }), let task, !task.contextID.isEmpty, binding.contextID != task.contextID {
            throw SaveA2AConversationError.taskBelongsToAnotherContext
        }
        let saved = try await saveConversationUseCase.execute(
            conversation,
            expectedBase: expectedBase,
            creationPlacement: nil
        )
        guard let task, !task.contextID.isEmpty else { return saved }
        let cardURL = await cardURLForAgent(agentID)
        try await repository.saveAgentBinding(ConversationAgentBinding(
            conversationId: saved.id,
            agentID: agentID,
            contextID: task.contextID,
            lastTaskID: task.id.isEmpty ? nil : task.id,
            cardURL: cardURL,
            updatedAt: saved.updatedAt
        ))
        return saved
    }
}

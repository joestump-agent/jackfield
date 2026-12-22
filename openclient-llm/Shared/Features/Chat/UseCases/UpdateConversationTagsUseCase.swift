//
//  UpdateConversationTagsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 01/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol UpdateConversationTagsUseCaseProtocol: Sendable {
    @discardableResult
    func execute(_ conversationId: UUID, tags: [ConversationTag]) async throws -> [ConversationTag]
}

struct UpdateConversationTagsUseCase: UpdateConversationTagsUseCaseProtocol {
    // MARK: - Properties

    private let repository: ConversationRepositoryProtocol

    // MARK: - Init

    init(repository: ConversationRepositoryProtocol = ConversationRepository()) {
        self.repository = repository
    }

    // MARK: - Execute

    @discardableResult
    func execute(_ conversationId: UUID, tags: [ConversationTag]) async throws -> [ConversationTag] {
        let updatedTags = try await repository.updateTags(conversationId, tags: tags)?.tags ?? []
        var record = (try? await repository.loadCustomizationLedgerRecord(for: conversationId))
            ?? CustomizationLedgerRecord(conversationId: conversationId)
        record = CustomizationLedgerRecord(
            conversationId: record.conversationId,
            isTitleUserOwned: record.isTitleUserOwned,
            areTagsUserOwned: true,
            isProjectUserOwned: record.isProjectUserOwned,
            automaticRunCompleted: record.automaticRunCompleted,
            updatedAt: Date()
        )
        try await repository.saveCustomizationLedgerRecord(record)
        return updatedTags
    }
}

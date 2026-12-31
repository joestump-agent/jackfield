//
//  SessionInfoViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

@Observable
@MainActor
final class SessionInfoViewModel {
    enum LoadState: Equatable {
        case notNeeded
        case loading
        case loaded(SessionInfoSection)
        case failed
    }

    private let catalog: A2AAgentCatalog
    private let folderRepository: any ConversationFolderRepositoryProtocol

    private(set) var organizationState: LoadState = .notNeeded
    private(set) var cardState: LoadState = .notNeeded

    private var conversationID: UUID?
    private var agentCardURL: String?
    private var organizationGeneration = 0
    private var cardGeneration = 0
    private var organizationTask: Task<Void, Never>?
    private var cardTask: Task<Void, Never>?

    init(
        catalog: A2AAgentCatalog = A2AAgentCatalog(),
        folderRepository: any ConversationFolderRepositoryProtocol = ConversationFolderRepository()
    ) {
        self.catalog = catalog
        self.folderRepository = folderRepository
    }

    isolated deinit {
        organizationTask?.cancel()
        cardTask?.cancel()
    }

    func load(_ info: SessionInfo) {
        organizationGeneration += 1
        cardGeneration += 1
        organizationTask?.cancel()
        cardTask?.cancel()
        conversationID = info.localID
        agentCardURL = info.agentCardURL
        organizationState = .loading
        cardState = info.agentCardURL == nil ? .notNeeded : .loading
        startOrganization(conversationID: info.localID, generation: organizationGeneration)
        if let cardURL = info.agentCardURL {
            startCard(cardURL: cardURL, generation: cardGeneration)
        }
    }

    func retryOrganization() {
        guard let conversationID else { return }
        organizationGeneration += 1
        organizationTask?.cancel()
        organizationState = .loading
        startOrganization(conversationID: conversationID, generation: organizationGeneration)
    }

    func retryCard() {
        guard let agentCardURL else {
            cardState = .notNeeded
            return
        }
        cardGeneration += 1
        cardTask?.cancel()
        cardState = .loading
        startCard(cardURL: agentCardURL, generation: cardGeneration)
    }

    private func startOrganization(conversationID: UUID, generation: Int) {
        organizationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await self.folderRepository.load()
                guard generation == self.organizationGeneration, !Task.isCancelled else { return }
                self.organizationState = .loaded(
                    SessionInfoProjection.organizationSection(
                        snapshot: snapshot,
                        conversationID: conversationID
                    )
                )
            } catch {
                guard generation == self.organizationGeneration, !Task.isCancelled else { return }
                self.organizationState = .failed
            }
        }
    }

    private func startCard(cardURL: String, generation: Int) {
        cardTask = Task { [weak self] in
            guard let self else { return }
            guard let url = URL(string: cardURL) else {
                guard generation == self.cardGeneration, !Task.isCancelled else { return }
                self.cardState = .failed
                return
            }
            do {
                let card = try await self.catalog.currentCard(at: url)
                guard generation == self.cardGeneration, !Task.isCancelled else { return }
                self.cardState = .loaded(SessionInfoProjection.currentCardSection(card))
            } catch {
                guard generation == self.cardGeneration, !Task.isCancelled else { return }
                self.cardState = .failed
            }
        }
    }
}

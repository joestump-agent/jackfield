//
//  GetConversationStartersUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

protocol GetConversationStartersUseCaseProtocol: Sendable {
    func execute(count: Int) -> [ConversationStarter]
    func execute(count: Int, context: CustomizationStarterContext) -> [ConversationStarter]
    func isStaleOrMissing(context: CustomizationStarterContext) -> Bool
    func regenerate(context: CustomizationStarterContext) async throws -> [ConversationStarter]?
    func regenerateIfNeeded(context: CustomizationStarterContext) async throws -> [ConversationStarter]?
}

extension GetConversationStartersUseCaseProtocol {
    func execute(count: Int) -> [ConversationStarter] {
        execute(count: count, context: .model)
    }

    func execute(count: Int, context: CustomizationStarterContext) -> [ConversationStarter] {
        execute(count: count)
    }

    func regenerate(context: CustomizationStarterContext) async throws -> [ConversationStarter]? {
        nil
    }

    func regenerateIfNeeded(context: CustomizationStarterContext) async throws -> [ConversationStarter]? {
        nil
    }
}

struct GetConversationStartersUseCase: GetConversationStartersUseCaseProtocol {
    // MARK: - Properties

    private let service: CustomizationStarterPoolServiceProtocol

    // MARK: - Init

    init(service: CustomizationStarterPoolServiceProtocol = CustomizationStarterPoolService()) {
        self.service = service
    }

    init(
        manager: ConversationStartersManagerProtocol,
        settingsManager: SettingsManagerProtocol = SettingsManager()
    ) {
        self.service = CustomizationStarterPoolService(
            staticManager: manager,
            settingsManager: settingsManager
        )
    }

    // MARK: - Execute

    func execute(count: Int) -> [ConversationStarter] {
        execute(count: count, context: .model)
    }

    func execute(count: Int, context: CustomizationStarterContext) -> [ConversationStarter] {
        service.starters(count: count, for: context)
    }

    func isStaleOrMissing(context: CustomizationStarterContext) -> Bool {
        service.isStaleOrMissing(for: context)
    }

    func regenerate(context: CustomizationStarterContext) async throws -> [ConversationStarter]? {
        try await service.regenerate(for: context, force: true)
    }

    func regenerateIfNeeded(context: CustomizationStarterContext) async throws -> [ConversationStarter]? {
        try await service.regenerateIfNeeded(for: context)
    }
}

//
//  ResetAppDataUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol ResetAppDataUseCaseProtocol: Sendable {
    func execute() async throws
    @discardableResult func executeChecked() async throws -> Bool
}

extension ResetAppDataUseCaseProtocol {
    // Existing conformers remain source-compatible, but cannot claim a checked reset without
    // implementing revocation-aware cleanup themselves.
    @discardableResult
    func executeChecked() async throws -> Bool { false }
}

struct ResetAppDataUseCase: ResetAppDataUseCaseProtocol {
    // MARK: - Properties

    private let settingsManager: SettingsManagerProtocol
    private let conversationRepository: ConversationRepositoryProtocol
    private let userProfileManager: UserProfileManagerProtocol
    private let memoryManager: MemoryManagerProtocol
    private let promptTemplateRepository: PromptTemplateRepositoryProtocol
    private let categoryOperationGate: CloudCategoryOperationGate
    private let mutationGate: CloudSynchronizationMutationGate
    private let scheduledTaskStore: ScheduledTaskStore
    private let a2aAgentStore: A2AAgentStoreProtocol

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        conversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        userProfileManager: UserProfileManagerProtocol = UserProfileManager(),
        memoryManager: MemoryManagerProtocol = MemoryManager(),
        promptTemplateRepository: PromptTemplateRepositoryProtocol = PromptTemplateRepository(),
        categoryOperationGate: CloudCategoryOperationGate = .shared,
        mutationGate: CloudSynchronizationMutationGate = .shared,
        scheduledTaskStore: ScheduledTaskStore = .shared,
        a2aAgentStore: A2AAgentStoreProtocol = A2AAgentStore.shared
    ) {
        self.settingsManager = settingsManager
        self.conversationRepository = conversationRepository
        self.userProfileManager = userProfileManager
        self.memoryManager = memoryManager
        self.promptTemplateRepository = promptTemplateRepository
        self.categoryOperationGate = categoryOperationGate
        self.mutationGate = mutationGate
        self.scheduledTaskStore = scheduledTaskStore
        self.a2aAgentStore = a2aAgentStore
    }

    // MARK: - Execute

    func execute() async throws {
        try await mutationGate.perform {
            try await self.categoryOperationGate.fence {
                try await self.conversationRepository.validateLocalReset()
                try await self.userProfileManager.validateLocalReset()
                try await self.memoryManager.validateLocalReset()
                try await self.promptTemplateRepository.validateLocalReset()

                Self.removeLegacyDeviceModelStorage()
                try await self.conversationRepository.cancelSynchronizationAndDeleteAll()
                try await self.userProfileManager.deleteLocalProfile()
                try await self.memoryManager.deleteLocalData()
                try await self.promptTemplateRepository.deleteAllLocal()
                await self.settingsManager.deleteAll()
                await self.a2aAgentStore.refreshAgents()
                try? await self.scheduledTaskStore.deleteAll()
            }
        }
    }

    /// Checked reset performs revocation before removing any local data and returns false when
    /// settings/keychain cleanup cannot complete.
    @discardableResult
    func executeChecked() async throws -> Bool {
        try await mutationGate.perform {
            try await self.categoryOperationGate.fence {
                try await self.conversationRepository.validateLocalReset()
                try await self.userProfileManager.validateLocalReset()
                try await self.memoryManager.validateLocalReset()
                try await self.promptTemplateRepository.validateLocalReset()

                let settingsDeleted = await self.settingsManager.deleteAllChecked()
                await self.a2aAgentStore.refreshAgents()
                guard settingsDeleted else { return false }

                Self.removeLegacyDeviceModelStorage()
                try await self.conversationRepository.cancelSynchronizationAndDeleteAll()
                try await self.userProfileManager.deleteLocalProfile()
                try await self.memoryManager.deleteLocalData()
                try await self.promptTemplateRepository.deleteAllLocal()
                try? await self.scheduledTaskStore.deleteAll()
                return true
            }
        }
    }

    // The retired on-device models lived in their own Application Support folder.
    nonisolated static func removeLegacyDeviceModelStorage() {
        let root = URL.applicationSupportDirectory.appending(component: "DeviceModels", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        try? FileManager.default.removeItem(at: root)
    }
}

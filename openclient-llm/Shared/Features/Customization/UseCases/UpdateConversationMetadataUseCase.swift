//
//  UpdateConversationMetadataUseCase.swift
//  openclient-llm
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Update Conversation Metadata Use Case
//
// Orchestrates automatic and manual conversation metadata generation (title, tags, project)
// using CustomizationGenerator and persists generated values via repository mutations.
// Evaluates per-field user ownership from the local customization ledger so user-edited fields
// are never overwritten. Private chats and conversations without an assistant reply are skipped.
//
// @joestump 12/22/2026 - Created for automatic and manual conversation metadata generation.

protocol UpdateConversationMetadataProtocol: Sendable {
    @discardableResult
    func execute(
        conversationId: UUID,
        isAutomaticRun: Bool
    ) async throws -> Conversation?
}

struct UpdateConversationMetadataUseCase: UpdateConversationMetadataProtocol {
    private struct EligibleFields {
        let isTitleEligible: Bool
        let isTagsEligible: Bool
        let isProjectEligible: Bool
    }

    // MARK: - Properties

    private let generator: CustomizationGeneratorProtocol
    private let repository: ConversationRepositoryProtocol
    private let folderRepository: ConversationFolderRepositoryProtocol
    private let settingsManager: SettingsManagerProtocol

    // MARK: - Init

    init(
        generator: CustomizationGeneratorProtocol = CustomizationGenerator(),
        repository: ConversationRepositoryProtocol = ConversationRepository(),
        folderRepository: ConversationFolderRepositoryProtocol = ConversationFolderRepository(),
        settingsManager: SettingsManagerProtocol = SettingsManager()
    ) {
        self.generator = generator
        self.repository = repository
        self.folderRepository = folderRepository
        self.settingsManager = settingsManager
    }

    // MARK: - Execute

    @discardableResult
    func execute(
        conversationId: UUID,
        isAutomaticRun: Bool
    ) async throws -> Conversation? {
        guard settingsManager.getSelectedCustomizationModelId() != nil else { return nil }

        let ledgerRecord = (try? await repository.loadCustomizationLedgerRecord(for: conversationId))
            ?? CustomizationLedgerRecord(conversationId: conversationId)
        // Every turn asks, and one run is all a chat gets: nothing is loaded, and `nil` says that nothing changed.
        if isAutomaticRun && ledgerRecord.automaticRunCompleted { return nil }

        guard let conversation = try await repository.loadLocal(id: conversationId) else { return nil }

        let assistantMessages = conversation.messages.filter {
            $0.role == .assistant && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !assistantMessages.isEmpty else { return nil }

        let eligibleFields = await determineEligibleFields(
            conversation: conversation,
            ledgerRecord: ledgerRecord,
            isAutomaticRun: isAutomaticRun
        )

        if !eligibleFields.isTitleEligible && !eligibleFields.isTagsEligible && !eligibleFields.isProjectEligible {
            if isAutomaticRun && !ledgerRecord.automaticRunCompleted {
                try await markAutomaticRunCompleted(for: ledgerRecord)
            }
            return conversation
        }

        let folderSnapshot = (try? await folderRepository.load())
            ?? ConversationFolderSnapshot(folders: [], memberships: [])
        let existingFolderNames = folderSnapshot.folders.map(\.name)
        // The tags in use are the only thing the other chats are needed for.
        let conversations = try await repository.loadLocal()
        let existingTagNames = collectAllTagNames(from: conversations)
        let targetContext = buildTargetContext(for: conversation)
        let transcriptExcerpt = buildTranscriptExcerpt(from: conversation.messages)

        let metadata: CustomizationMetadata?
        do {
            metadata = try await generator.generateMetadata(
                targetContext: targetContext,
                existingTagNames: existingTagNames,
                existingProjectNames: existingFolderNames,
                transcriptExcerpt: transcriptExcerpt
            )
        } catch is CancellationError {
            return conversation
        } catch {
            // The chat is left as it is and the next write asks again; the ledger is not marked.
            LogManager.error("Customization metadata generation failed type=\(type(of: error)) category=chat")
            return conversation
        }
        guard let metadata else {
            return conversation
        }

        let resultConversation = await applyMetadataUpdates(
            metadata: metadata,
            conversation: conversation,
            eligibleFields: eligibleFields,
            folderSnapshot: folderSnapshot,
            existingConversations: conversations
        )

        if isAutomaticRun || !ledgerRecord.automaticRunCompleted {
            try? await markAutomaticRunCompleted(for: ledgerRecord)
        }

        return (try? await repository.loadLocal(id: conversationId)) ?? resultConversation
    }

    // MARK: - Private Helpers

    private func determineEligibleFields(
        conversation: Conversation,
        ledgerRecord: CustomizationLedgerRecord,
        isAutomaticRun: Bool
    ) async -> EligibleFields {
        let isTitleEligible = isTitleEligibleForGeneration(
            conversation: conversation,
            ledgerRecord: ledgerRecord,
            isAutomaticRun: isAutomaticRun
        )
        let isTagsEligible = !ledgerRecord.areTagsUserOwned && conversation.tags.isEmpty
        let isUnplacedConv = ledgerRecord.isProjectUserOwned ? false : await isUnplaced(conversationId: conversation.id)
        let isProjectEligible = !ledgerRecord.isProjectUserOwned && isUnplacedConv

        return EligibleFields(
            isTitleEligible: isTitleEligible,
            isTagsEligible: isTagsEligible,
            isProjectEligible: isProjectEligible
        )
    }

    private func markAutomaticRunCompleted(for record: CustomizationLedgerRecord) async throws {
        let currentRecord = (try? await repository.loadCustomizationLedgerRecord(for: record.conversationId))
            ?? record
        let updatedRecord = CustomizationLedgerRecord(
            conversationId: currentRecord.conversationId,
            isTitleUserOwned: currentRecord.isTitleUserOwned,
            areTagsUserOwned: currentRecord.areTagsUserOwned,
            isProjectUserOwned: currentRecord.isProjectUserOwned,
            automaticRunCompleted: true,
            updatedAt: Date()
        )
        try await repository.saveCustomizationLedgerRecord(updatedRecord)
    }

    private func applyMetadataUpdates(
        metadata: CustomizationMetadata,
        conversation: Conversation,
        eligibleFields: EligibleFields,
        folderSnapshot: ConversationFolderSnapshot,
        existingConversations: [Conversation]
    ) async -> Conversation {
        var updatedConv = conversation
        var didChange = false
        // A project move announces itself.
        defer { if didChange { NotificationCenter.default.postConversationDidUpdate(conversation.id) } }

        if eligibleFields.isTitleEligible,
           let proposedTitle = metadata.title,
           !proposedTitle.isEmpty,
           proposedTitle != conversation.title {
            if let updated = try? await repository.rename(conversation.id, title: proposedTitle) {
                updatedConv = updated
                didChange = true
            }
        }

        if eligibleFields.isTagsEligible, !metadata.tags.isEmpty {
            let mappedTags = mapTags(metadata.tags, existingConversations: existingConversations)
            if let updated = try? await repository.updateTags(conversation.id, tags: mappedTags) {
                updatedConv = updated
                didChange = true
            }
        }

        if eligibleFields.isProjectEligible, let proposedProject = metadata.project, !proposedProject.isEmpty {
            if let matchingFolder = folderSnapshot.folders.first(where: {
                $0.name.localizedCaseInsensitiveCompare(proposedProject) == .orderedSame
            }) {
                try? await folderRepository.move([conversation.id], to: matchingFolder.id)
            }
        }

        return updatedConv
    }

    private func isTitleEligibleForGeneration(
        conversation: Conversation,
        ledgerRecord: CustomizationLedgerRecord,
        isAutomaticRun: Bool
    ) -> Bool {
        guard !ledgerRecord.isTitleUserOwned else { return false }
        if !isAutomaticRun {
            return true
        }
        let trimmed = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == String(localized: "New Conversation") {
            return true
        }
        let firstUserText = conversation.messages.first(where: { $0.role == .user })?.content ?? ""
        let derivedModelTitle = firstUserText.isEmpty
            ? String(localized: "New Conversation")
            : String(firstUserText.prefix(50))
        if trimmed == derivedModelTitle {
            return true
        }
        let derivedAgentTitle = String(firstUserText.prefix(50))
        if trimmed == derivedAgentTitle {
            return true
        }
        let firstLine = firstUserText.components(separatedBy: .newlines).first ?? ""
        let derivedAgentTitleLine = String(firstLine.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == derivedAgentTitleLine {
            return true
        }
        if let agentID = conversation.legacyKagentAgentID,
           let agent = A2AAgentStore.shared.listAgents().first(where: { $0.id == agentID }) {
            if trimmed == agent.name {
                return true
            }
        }
        return false
    }

    private func isUnplaced(conversationId: UUID) async -> Bool {
        guard let snapshot = try? await folderRepository.load() else { return true }
        return snapshot.folderID(for: conversationId) == nil
    }

    private func collectAllTagNames(from conversations: [Conversation]) -> [String] {
        var names: [String] = []
        var seen = Set<String>()
        for conversation in conversations {
            for tag in conversation.tags {
                let lower = tag.name.lowercased()
                if !seen.contains(lower) {
                    seen.insert(lower)
                    names.append(tag.name)
                }
            }
        }
        return names
    }

    private func buildTargetContext(for conversation: Conversation) -> String {
        if let agentID = conversation.legacyKagentAgentID {
            if let agent = A2AAgentStore.shared.listAgents().first(where: { $0.id == agentID }) {
                var parts = [agent.name]
                if !agent.description.isEmpty {
                    parts.append(agent.description)
                }
                let skillsText = agent.skills.map(\.name).joined(separator: ", ")
                if !skillsText.isEmpty {
                    parts.append("Skills: \(skillsText)")
                }
                let context = parts.joined(separator: "\n")
                if context.count > CustomizationPrompt.agentCardCharacterBudget {
                    return String(context.prefix(CustomizationPrompt.agentCardCharacterBudget))
                }
                return context
            }
            return agentID
        }
        return conversation.modelId
    }

    private func buildTranscriptExcerpt(from messages: [ChatMessage]) -> String {
        let lines = messages
            .filter { $0.role == .user || $0.role == .assistant }
            .compactMap { msg -> String? in
                let roleName = msg.role == .user ? "User" : "Assistant"
                let text = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return "\(roleName): \(text)"
            }
        return lines.joined(separator: "\n")
    }

    private func mapTags(_ proposedTagNames: [String], existingConversations: [Conversation]) -> [ConversationTag] {
        var existingTagsByName: [String: ConversationTag] = [:]
        for conv in existingConversations {
            for tag in conv.tags {
                let key = tag.name.lowercased()
                if existingTagsByName[key] == nil {
                    existingTagsByName[key] = tag
                }
            }
        }

        var result: [ConversationTag] = []
        var usedColors = Set(existingTagsByName.values.map(\.color))

        for rawName in proposedTagNames {
            let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if let existing = existingTagsByName[key] {
                result.append(ConversationTag(name: existing.name, color: existing.color))
            } else {
                let name = String(trimmed.prefix(24))
                let color = TagColor.allCases.first(where: { !usedColors.contains($0) })
                    ?? TagColor.allCases[abs(name.hashValue) % TagColor.allCases.count]
                usedColors.insert(color)
                result.append(ConversationTag(name: name, color: color))
            }
        }
        return result
    }
}

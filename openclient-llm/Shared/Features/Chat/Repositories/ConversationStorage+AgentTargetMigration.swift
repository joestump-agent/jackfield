//
//  ConversationStorage+AgentTargetMigration.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2A target migration

extension ConversationStorage {
    nonisolated static let agentTargetMigrationFileName = "ConversationAgentTargetMigration.json"

    private struct MigrationMarker: Codable {
        let version: Int
    }

    /// Migrates the kagent mirror shape written through backup version 2 once per local store.
    /// The old agent id remains the local id only to retain the association: no kagent address is
    /// turned into an A2A endpoint. Its session id is the context id kagent already used on A2A.
    func migrateLegacyAgentTargetsIfNeeded() throws {
        try ensureDirectoryExists()
        let markerURL = documentsURL.appendingPathComponent(Self.agentTargetMigrationFileName)
        guard !fileManager.fileExists(atPath: markerURL.path) else { return }
        let conversations = try loadLocalConversationFiles().values.map(\.value)
        let pending = try loadPendingMutationBases()
        let legacyBindings = try readAgentBindings()
        let hasLegacyBinding = legacyBindings.contains {
            $0.sessionID != nil || $0.signInID != nil
        }
        guard conversations.contains(where: \.isKagentChat)
                || pending.values.contains(where: \.isKagentChat)
                || hasLegacyBinding else {
            try writeMigrationMarker(to: markerURL)
            return
        }

        let transaction = try ConversationLocalTransaction(fileManager: fileManager, documentsURL: documentsURL)
        do {
            var verification = ConversationLocalTransaction.Verification()
            let migratedIDs = try migrateConversations(
                conversations,
                write: saveLocal,
                expected: &verification.conversations
            )
            var pendingVerification: [UUID: Conversation] = [:]
            _ = try migrateConversations(
                Array(pending.values),
                write: replacePendingMutationBase,
                expected: &pendingVerification,
                advancesRevision: false
            )
            verification.pendingMutationBases = pendingVerification
            try migrateBindings(
                legacyBindings,
                migratedConversationIDs: migratedIDs.union(pendingVerification.keys)
            )
            try writeMigrationMarker(to: markerURL)
            try transaction.commit(verifying: verification)
        } catch {
            try transaction.rollback()
            throw error
        }
    }

    private func migrateConversations(
        _ conversations: [Conversation],
        write: (Conversation) throws -> Void,
        expected: inout [UUID: Conversation],
        advancesRevision: Bool = true
    ) throws -> Set<UUID> {
        var migratedIDs: Set<UUID> = []
        for original in conversations {
            guard let legacyID = original.kagentAgentID else { continue }
            var migrated = original
            migrated.modelId = Conversation.agentModelID(for: legacyID)
            migrated.serverId = nil
            if advancesRevision {
                migrated.updatedAt = Self.migrationRevision(after: original.updatedAt)
            }
            let canonical = try makeDecoder().decode(Conversation.self, from: makeEncoder().encode(migrated))
            try write(canonical)
            expected[original.id] = canonical
            migratedIDs.insert(original.id)
        }
        return migratedIDs
    }

    private func migrateBindings(
        _ bindings: [ConversationAgentBinding],
        migratedConversationIDs: Set<UUID>
    ) throws {
        var migrated: [UUID: ConversationAgentBinding] = [:]
        for binding in bindings {
            guard binding.sessionID != nil
                    || binding.signInID != nil
                    || migratedConversationIDs.contains(binding.conversationId) else {
                migrated[binding.conversationId] = binding
                continue
            }
            migrated[binding.conversationId] = ConversationAgentBinding(
                conversationId: binding.conversationId,
                agentID: binding.agentID,
                contextID: binding.contextID ?? binding.sessionID,
                lastTaskID: binding.lastTaskID,
                updatedAt: Self.migrationRevision(after: binding.updatedAt)
            )
        }
        for chat in try loadLocalConversations() where migratedConversationIDs.contains(chat.id) {
            guard let agentID = chat.a2aAgentID, migrated[chat.id] == nil else { continue }
            migrated[chat.id] = ConversationAgentBinding(
                conversationId: chat.id,
                agentID: agentID,
                updatedAt: Self.migrationRevision(after: chat.updatedAt)
            )
        }
        try writeAgentBindings(sortAgentBindings(Array(migrated.values)))
    }

    private func writeMigrationMarker(to url: URL) throws {
        let data = try makeEncoder().encode(MigrationMarker(version: 1))
        try writeIfChanged(data, to: url)
        guard try Data(contentsOf: url) == data else { throw CloudSyncError.invalidConversationData }
    }

    private static func migrationRevision(after date: Date) -> Date {
        max(Date(), date.addingTimeInterval(0.001))
    }
}

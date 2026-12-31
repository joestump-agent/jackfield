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

    /// Migrates the kagent mirror shape written through backup version 2 into its A2A form on
    /// every read rather than once per store: a `kagent:` conversation or binding that syncs in
    /// after an earlier pass found the store empty is migrated when it arrives. The old agent id
    /// remains the local id only to retain the association: no kagent address is turned into an
    /// A2A endpoint. Its session id is the context id kagent already used on A2A. Each migrated
    /// record keeps the revision it was written with plus the smallest tie-break, so an edit made
    /// on another device after the record still wins the merge.
    /// - returns: Whether a record changed.
    @discardableResult
    func migrateLegacyAgentTargetsIfNeeded() throws -> Bool {
        try ensureDirectoryExists()
        let markerURL = documentsURL.appendingPathComponent(Self.agentTargetMigrationFileName)
        let legacyChats = try loadAllSummaries().filter(\.isLegacyKagentChat)
        let pending = try loadPendingMutationBases()
        let legacyBindings = try readAgentBindings()
        let hasLegacyBinding = legacyBindings.contains {
            $0.sessionID != nil || $0.signInID != nil
        }
        guard !legacyChats.isEmpty
                || pending.values.contains(where: \.isLegacyKagentChat)
                || hasLegacyBinding else {
            try writeMigrationMarker(to: markerURL)
            return false
        }
        let conversations = try legacyChats.compactMap { try loadLocalConversation(id: $0.id) }

        let transaction = try beginTransaction(changing: migrationPaths(
            conversationIDs: conversations.filter { $0.legacyKagentAgentID != nil }.map(\.id),
            pendingIDs: pending.values.filter { $0.legacyKagentAgentID != nil }.map(\.id)
        ))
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
        return true
    }

    private func migrateConversations(
        _ conversations: [Conversation],
        write: (Conversation) throws -> Void,
        expected: inout [UUID: Conversation],
        advancesRevision: Bool = true
    ) throws -> Set<UUID> {
        var migratedIDs: Set<UUID> = []
        for original in conversations {
            guard let legacyID = original.legacyKagentAgentID else { continue }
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
                cardURL: binding.cardURL,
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

    /// The revision a migrated record takes: the one it was written with, plus the smallest step
    /// that keeps the migrated copy ahead of an identical-revision one. Unlike a stamp of the
    /// current time it does not push a record edited elsewhere after the migration out of the way.
    private static func migrationRevision(after date: Date) -> Date {
        date.addingTimeInterval(0.001)
    }
}

// MARK: - Agent identity migration

extension ConversationStorage {
    /// Rewrites the agent references of the store to the identity every device derives from the
    /// agent's card. A conversation's `a2a:` model id and its binding's agent id move from the id
    /// a device's store happened to give the agent to the id its card derives, and a binding that
    /// names no card URL takes it from the record it resolves to, so the chat opens on every
    /// device that holds the agent. Records are matched by their current id, by the ids they
    /// carried before, or by the card URL a binding names.
    /// - returns: Whether a record changed.
    @discardableResult
    func migrateAgentIdentityReferences(agentRecords: [A2AAgentRecord]) throws -> Bool {
        try ensureDirectoryExists()
        guard !agentRecords.isEmpty else { return false }
        let index = AgentIdentityIndex(agentRecords)
        let pending = try loadPendingMutationBases()
        let bindings = try readAgentBindings()
        var bindingsByConversation = Dictionary(
            bindings.map { ($0.conversationId, $0) }, uniquingKeysWith: { first, _ in first }
        )

        let migratedChats = try identityMigratedChats(
            loadAllSummaries(), pending: Array(pending.values),
            bindingsByConversation: bindingsByConversation, index: index
        )
        let migratedBindings = identityMigratedBindings(bindings, index: index)
        guard !migratedChats.conversations.isEmpty || !migratedChats.pendingBases.isEmpty
                || !migratedBindings.isEmpty else { return false }

        let transaction = try beginTransaction(changing: migrationPaths(
            conversationIDs: migratedChats.conversations.keys,
            pendingIDs: migratedChats.pendingBases.keys
        ))
        do {
            var verification = ConversationLocalTransaction.Verification()
            for (_, canonical) in migratedChats.conversations {
                try saveLocal(canonical)
            }
            verification.conversations = migratedChats.conversations
            for (_, canonical) in migratedChats.pendingBases {
                try replacePendingMutationBase(canonical)
            }
            verification.pendingMutationBases = migratedChats.pendingBases
            if !migratedBindings.isEmpty {
                var allBindings = bindings
                for (conversationID, binding) in migratedBindings {
                    bindingsByConversation[conversationID] = binding
                    allBindings.removeAll { $0.conversationId == conversationID }
                    allBindings.append(binding)
                }
                try writeAgentBindings(sortAgentBindings(allBindings))
            }
            try transaction.commit(verifying: verification)
        } catch {
            try transaction.rollback()
            throw error
        }
        return true
    }

    /// The store's chats re-keyed onto the id their agent's card derives. Stored conversations
    /// take the revision they were written with plus the tie-break; pending mutation bases keep
    /// the revision they were written with, so an in-flight mutation still merges deterministically.
    private func identityMigratedChats(
        _ summaries: [ConversationOverview],
        pending: some Collection<Conversation>,
        bindingsByConversation: [UUID: ConversationAgentBinding],
        index: AgentIdentityIndex
    ) throws -> (conversations: [UUID: Conversation], pendingBases: [UUID: Conversation]) {
        var conversations: [UUID: Conversation] = [:]
        for summary in summaries {
            guard let record = identityRecord(
                for: summary, bindingsByConversation: bindingsByConversation, index: index
            ), let original = try loadLocalConversation(id: summary.id) else { continue }
            var migrated = original
            migrated.modelId = Conversation.agentModelID(for: record.derivedID)
            migrated.updatedAt = Self.migrationRevision(after: original.updatedAt)
            conversations[original.id] = try canonicalJSONConversation(migrated)
        }
        var pendingBases: [UUID: Conversation] = [:]
        for original in pending {
            guard let record = identityRecord(
                for: original, bindingsByConversation: bindingsByConversation, index: index
            ) else { continue }
            var migrated = original
            migrated.modelId = Conversation.agentModelID(for: record.derivedID)
            pendingBases[original.id] = try canonicalJSONConversation(migrated)
        }
        return (conversations, pendingBases)
    }

    /// The record a conversation resolves to: by the id it names, or by the card URL its binding
    /// names, when the conversation is an agent chat the record does not already name.
    private func identityRecord(
        for original: some ConversationIdentity,
        bindingsByConversation: [UUID: ConversationAgentBinding],
        index: AgentIdentityIndex
    ) -> A2AAgentRecord? {
        guard original.isA2AChat, let reference = original.a2aAgentID,
              let record = index.record(named: reference, cardURL: bindingsByConversation[original.id]?.cardURL),
              reference != record.derivedID else { return nil }
        return record
    }

    /// The bindings re-keyed onto the derived id, each taking the card URL of the record it
    /// resolves to when it names none.
    private func identityMigratedBindings(
        _ bindings: [ConversationAgentBinding],
        index: AgentIdentityIndex
    ) -> [UUID: ConversationAgentBinding] {
        var migratedBindings: [UUID: ConversationAgentBinding] = [:]
        for binding in bindings {
            guard let record = index.record(named: binding.agentID, cardURL: binding.cardURL) else { continue }
            let cardURL = binding.cardURL ?? (record.cardURL.isEmpty ? nil : record.cardURL)
            guard binding.agentID != record.derivedID || binding.cardURL != cardURL else { continue }
            migratedBindings[binding.conversationId] = ConversationAgentBinding(
                conversationId: binding.conversationId,
                agentID: record.derivedID,
                sessionID: binding.sessionID,
                contextID: binding.contextID,
                lastTaskID: binding.lastTaskID,
                cardURL: cardURL,
                signInID: binding.signInID,
                updatedAt: Self.migrationRevision(after: binding.updatedAt)
            )
        }
        return migratedBindings
    }
}

// MARK: - Agent Identity Index

/// The saved agent records indexed by every handle an agent chat can use to name them.
private nonisolated struct AgentIdentityIndex {
    private let recordsByID: [String: A2AAgentRecord]
    private let recordsByLegacyID: [String: A2AAgentRecord]
    private let recordsByCardURL: [String: A2AAgentRecord]

    init(_ agentRecords: [A2AAgentRecord]) {
        var recordsByID: [String: A2AAgentRecord] = [:]
        var recordsByLegacyID: [String: A2AAgentRecord] = [:]
        var recordsByCardURL: [String: A2AAgentRecord] = [:]
        for record in agentRecords {
            recordsByID[record.id] = record
            recordsByID[record.derivedID] = record
            for legacyID in record.legacyIDs where legacyID != record.id && legacyID != record.derivedID {
                recordsByLegacyID[legacyID] = record
            }
            recordsByCardURL[A2AAgentRecord.normalizedCardURL(record.cardURL)] = record
        }
        self.recordsByID = recordsByID
        self.recordsByLegacyID = recordsByLegacyID
        self.recordsByCardURL = recordsByCardURL
    }

    /// The record an agent reference names: by its current id, by an id it carried before, or by
    /// the card URL a binding names.
    func record(named reference: String, cardURL: String?) -> A2AAgentRecord? {
        if let record = recordsByID[reference] { return record }
        if let record = recordsByLegacyID[reference] { return record }
        guard let cardURL, !cardURL.isEmpty else { return nil }
        return recordsByCardURL[A2AAgentRecord.normalizedCardURL(cardURL)]
    }
}

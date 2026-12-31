//
//  ConversationStorage+TransactionPaths.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Transaction Paths

/// Which files each change touches. A path left out here is not restored when the change is rolled
/// back, so a change that writes a new file adds it here first.
extension ConversationStorage {
    typealias Transaction = ConversationLocalTransaction

    func beginTransaction(changing paths: Set<String>) throws -> Transaction {
        try Transaction(fileManager: fileManager, documentsURL: documentsURL, changing: paths)
    }

    func creationPaths(
        _ conversationId: UUID,
        attachmentKeys: some Sequence<CloudAttachmentKey>
    ) -> Set<String> {
        Transaction.attachmentPaths(attachmentKeys).union([
            Transaction.conversationPath(conversationId),
            ConversationFolderState.fileName
        ])
    }

    func deletionPaths(_ conversationId: UUID) -> Set<String> {
        [
            Transaction.conversationPath(conversationId),
            Transaction.pendingMutationPath(conversationId),
            Transaction.pendingDeletionPath(conversationId),
            Transaction.attachmentFolderPath(conversationId),
            Transaction.tombstonesPath,
            Self.pendingDraftRemovalFile,
            ConversationFolderState.fileName,
            ConversationAgentBinding.fileName
        ]
    }

    func migrationPaths(
        conversationIDs: some Sequence<UUID>,
        pendingIDs: some Sequence<UUID>
    ) -> Set<String> {
        Set(conversationIDs.map(Transaction.conversationPath))
            .union(pendingIDs.map(Transaction.pendingMutationPath))
            .union([ConversationAgentBinding.fileName, Self.agentTargetMigrationFileName])
    }

    /// Follows the writes of `commitSynchronizationTransaction`: a file whose bytes already match
    /// the output is not written, and one the output does not hold is removed.
    func synchronizationPaths(
        plan: SynchronizationPlan,
        knownAttachmentKeys: Set<CloudAttachmentKey>
    ) throws -> Set<String> {
        let output = plan.output
        var paths: Set<String> = [
            ConversationFolderState.fileName,
            ConversationAgentBinding.fileName,
            Transaction.tombstonesPath,
            Transaction.deleteAllMarkerPath,
            Self.pendingDraftRemovalFile
        ]
        paths.formUnion(plan.resolvedPendingMutationIds.map(Transaction.pendingMutationPath))
        paths.formUnion(plan.resolvedPendingDeletionIds.map(Transaction.pendingDeletionPath))

        let conversationIds = Set(output.conversations.map(\.id))
        for id in conversationIds {
            let stored = try? Data(contentsOf: conversationFileURL(for: id))
            if stored == nil || stored != output.conversationData[id] {
                paths.insert(Transaction.conversationPath(id))
            }
        }
        let storedURLs = try fileManager.contentsOfDirectory(
            at: directoryURL, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )
        for url in storedURLs where url.pathExtension == "json" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  !conversationIds.contains(id) else { continue }
            paths.insert("Conversations/\(url.lastPathComponent)")
        }

        var attachmentKeys = knownAttachmentKeys.subtracting(output.attachments.keys)
        for (key, data) in output.attachments where try localAttachmentData(for: key) != data {
            attachmentKeys.insert(key)
        }
        return paths.union(Transaction.attachmentPaths(attachmentKeys))
    }
}

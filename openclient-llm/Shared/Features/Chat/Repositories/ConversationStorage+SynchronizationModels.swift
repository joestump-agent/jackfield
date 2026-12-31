//
//  ConversationStorage+SynchronizationModels.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 11/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Synchronization Models

extension ConversationStorage {
    /// Changes one conversation. The second argument loads every conversation, so only a change
    /// that needs the whole library pays for reading it.
    typealias ConversationMutation = (inout Conversation, () throws -> [Conversation]) throws -> Void

    struct ConversationFiles {
        var values: [UUID: Conversation] = [:]
        var data: [UUID: Data] = [:]
    }

    struct MergedConversation {
        let conversation: Conversation
        let data: Data
        let source: Source
        let localInlineAttachmentData: [CloudAttachmentKey: Data]
        let cloudInlineAttachmentData: [CloudAttachmentKey: Data]
    }

    enum Source: Equatable {
        case local
        case cloud
        case equivalent
    }

    struct SynchronizationPlan {
        var output: ConversationCloudSyncOutput
        let mutatedConversation: Conversation?
        let resolvedPendingMutationIds: Set<UUID>
        let resolvedPendingDeletionIds: Set<UUID>
        let localAttachmentKeys: Set<CloudAttachmentKey>
        let localConflictAttachmentKeys: Set<CloudAttachmentKey>
        let localDrafts: ChatDraftStore.Snapshot
        let draftRemoval: ChatDraftStore.Removal?

        var stagedDrafts: ChatDraftStore.Snapshot {
            localDrafts.merging(output.drafts) { _, winner in winner }
        }
    }
}

//
//  ConversationStorage+Summaries.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Summaries

extension ConversationStorage {
    /// A summary and the state of the file it was made from. Chats are written by replacing their
    /// file, so any write, rollback or sync gives the file another state and the summary is made
    /// again. Nothing has to report a change.
    struct StoredSummary {
        /// `nil` when the file system could not tell, so that the summary is not used again.
        let file: FileState?
        let summary: ConversationOverview
    }

    /// A chat and the state of the file it was decoded from. As with a summary, a write by anyone
    /// gives the file another state, so a chat that changed is never answered from here.
    struct DecodedChat {
        let file: FileState?
        let conversation: Conversation
    }

    struct FileState: Equatable {
        static let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .fileIdentifierKey]

        let modifiedAt: Date
        let size: Int
        let identifier: UInt64

        init?(_ url: URL) throws {
            let values = try url.resourceValues(forKeys: Self.keys)
            guard let modifiedAt = values.contentModificationDate,
                  let size = values.fileSize,
                  let identifier = values.fileIdentifier else { return nil }
            self.modifiedAt = modifiedAt
            self.size = size
            self.identifier = identifier
        }
    }

    /// What the widgets show: the chats changed last, the pinned ones and every tag in use.
    struct WidgetSummary: Sendable {
        let recent: [ConversationOverview]
        let pinned: [ConversationOverview]
        let tagNames: [String]
    }

    func loadWidgetSummary(recentCount: Int) throws -> WidgetSummary {
        let summaries = try loadSummaries()
        return WidgetSummary(
            recent: Array(summaries.prefix(recentCount)),
            pinned: summaries.filter(\.isPinned),
            tagNames: Set(summaries.flatMap(\.tagNames)).sorted()
        )
    }

    /// The same chats in the same order as `loadLocal()`. Only the files that changed since their
    /// summary was made are decoded.
    func loadSummaries() throws -> [ConversationOverview] {
        try ensureDirectoryExists()
        return try visibleChats(loadAllSummaries())
    }

    /// Every stored chat, those a deletion covers included, in no order.
    func loadAllSummaries() throws -> [ConversationOverview] {
        var current: [UUID: StoredSummary] = [:]
        for url in try localConversationURLs() {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  current[id] == nil else {
                throw CloudSyncError.invalidConversationData
            }
            if let file = try FileState(url), storedSummaries[id]?.file == file {
                current[id] = storedSummaries[id]
            } else {
                _ = try readConversation(at: url)
                current[id] = storedSummaries[id]
            }
        }
        storedSummaries = current
        return current.values.map(\.summary)
    }

    func localConversationURLs() throws -> [URL] {
        try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: Array(FileState.keys),
            options: .skipsHiddenFiles
        ).filter { $0.pathExtension == "json" }
    }

    /// Every read of a stored chat goes through here, so the summary of a chat that was read anyway
    /// costs no second decode. The state is taken before the bytes: a file replaced in between is
    /// read again the next time.
    func readConversation(at url: URL) throws -> (conversation: Conversation, data: Data) {
        let file = try FileState(url)
        let data = try Data(contentsOf: url)
        let conversation = try makeDecoder().decode(Conversation.self, from: data)
        try conversation.validateContextMetadata()
        guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) == conversation.id else {
            throw CloudSyncError.invalidConversationData
        }
        storedSummaries[conversation.id] = StoredSummary(file: file, summary: ConversationOverview(conversation))
        return (conversation, data)
    }

    /// Leaves out the chats a deletion covers and puts the ones changed last first.
    func visibleChats<Chat: ConversationIdentity>(_ chats: [Chat]) throws -> [Chat] {
        let tombstones = try loadTombstones()
        let marker = try loadDeleteAllMarker()
        let pendingDeletionIds = try loadPendingDeletionIds()
        return chats
            .filter {
                !pendingDeletionIds.contains($0.id)
                    && shouldKeep($0, tombstones: tombstones, marker: marker)
            }
            .sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.id.uuidString < $1.id.uuidString
            }
    }
}

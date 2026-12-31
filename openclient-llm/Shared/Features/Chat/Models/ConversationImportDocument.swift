//
//  ConversationImportDocument.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// A backup as an import reads it: a `ConversationExportDocument` whose attachments are bytes rather than base64 text.
///
/// Each payload is turned into bytes as it is read, so the text of all of them is never in memory at once. Reading
/// throws `CancellationError` when its task is cancelled.
nonisolated struct ConversationImportDocument: Decodable, Sendable {
    // MARK: - Supporting Types

    nonisolated struct ImportedConversation: Decodable, Sendable {
        private enum CodingKeys: String, CodingKey {
            case conversation
            case attachments
        }

        let conversation: Conversation
        let attachments: [ImportedAttachment]

        init(from decoder: Decoder) throws {
            try Task.checkCancellation()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            conversation = try container.decode(Conversation.self, forKey: .conversation)
            attachments = try container.decode([ImportedAttachment].self, forKey: .attachments)
        }
    }

    nonisolated struct ImportedAttachment: Decodable, Sendable {
        private enum CodingKeys: String, CodingKey {
            case messageId
            case attachmentId
            case data
        }

        let messageId: UUID
        let attachmentId: UUID
        /// `nil` when the text is not base64, which skips the attachment and keeps the document valid.
        let data: Data?

        init(from decoder: Decoder) throws {
            try Task.checkCancellation()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            messageId = try container.decode(UUID.self, forKey: .messageId)
            attachmentId = try container.decode(UUID.self, forKey: .attachmentId)
            let text = try container.decode(String.self, forKey: .data)
            data = Data(base64Encoded: text)
            (decoder.userInfo[ConversationImportDocument.progressKey] as? ReadProgress)?.add(text.utf8.count)
        }
    }

    /// How much of the file its attachments made up so far.
    private final class ReadProgress: Sendable {
        private let fileSize: Int
        private let report: @Sendable (Double) -> Void
        private let bytes = LockedBox((read: 0, reportedPercent: 0))

        init(fileSize: Int, report: @escaping @Sendable (Double) -> Void) {
            self.fileSize = max(fileSize, 1)
            self.report = report
        }

        func add(_ count: Int) {
            let percent: Int? = bytes.withValue { bytes in
                bytes.read += count
                let percent = min(bytes.read * 100 / fileSize, 99)
                guard percent > bytes.reportedPercent else { return nil }
                bytes.reportedPercent = percent
                return percent
            }
            if let percent { report(Double(percent) / 100) }
        }
    }

    // MARK: - Properties

    private static let progressKey = CodingUserInfoKey(rawValue: "conversationImportProgress")

    let format: String
    let version: Int
    let exportedAt: Date
    let conversations: [ImportedConversation]
    let folders: [ConversationFolder]?
    let memberships: [ConversationFolderMembership]?
    let agentBindings: [ConversationAgentBinding]?

    // MARK: - Public

    static func read(_ data: Data, onProgress: @escaping @Sendable (Double) -> Void) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let progressKey {
            decoder.userInfo[progressKey] = ReadProgress(fileSize: data.count, report: onProgress)
        }
        return try decoder.decode(Self.self, from: data)
    }
}

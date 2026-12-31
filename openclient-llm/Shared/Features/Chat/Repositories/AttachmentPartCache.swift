//
//  AttachmentPartCache.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/31/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// What each attachment of one turn became in the request: its encoded image or its extracted text.
///
/// Every round of a turn sends the same attachments again, so a later round takes them from here instead
/// of reading, encoding, or extracting them a second time. The repository of a turn owns the cache, and
/// both end with the turn. A failed read is not kept, so the next round tries the file again.
nonisolated final class AttachmentPartCache: Sendable {
    // MARK: - Supporting Types

    enum Entry: Sendable {
        case part(ContentPart)
        /// Nothing to send: an image over the size limit, or a document without text.
        case omitted
    }

    private struct Key: Hashable {
        let id: UUID
        let type: ChatMessage.AttachmentType
        let fileName: String
        let mimeType: String

        init(_ attachment: ChatMessage.Attachment) {
            id = attachment.id
            type = attachment.type
            fileName = attachment.fileName
            mimeType = attachment.mimeType
        }
    }

    private struct Storage {
        var entries: [Key: Entry] = [:]
        var bytes = 0
    }

    // MARK: - Properties

    /// Room for nine images of the largest size an image may have, once encoded.
    static let defaultMaximumBytes = 64 * 1_024 * 1_024

    private let maximumBytes: Int
    private let storage = LockedBox(Storage())

    // MARK: - Init

    init(maximumBytes: Int = AttachmentPartCache.defaultMaximumBytes) {
        self.maximumBytes = maximumBytes
    }

    // MARK: - Public

    func entry(for attachment: ChatMessage.Attachment) -> Entry? {
        storage.withValue { $0.entries[Key(attachment)] }
    }

    /// Keeps `entry` while there is room. Nothing is evicted: every round walks the attachments in the same
    /// order, so evicting the oldest one would miss each time.
    func store(_ entry: Entry, for attachment: ChatMessage.Attachment) {
        let key = Key(attachment)
        let bytes = Self.byteCount(of: entry)
        storage.withValue { storage in
            guard storage.entries[key] == nil, storage.bytes + bytes <= maximumBytes else { return }
            storage.entries[key] = entry
            storage.bytes += bytes
        }
    }

    // MARK: - Private

    private static func byteCount(of entry: Entry) -> Int {
        guard case .part(let part) = entry else { return 0 }
        return (part.text?.utf8.count ?? 0) + (part.imageUrl?.url.utf8.count ?? 0)
    }
}

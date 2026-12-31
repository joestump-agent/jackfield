//
//  RenderedMarkdownCache.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The Markdown of recent messages as it was last rendered, so that a message a reader comes back to shows formatted in
/// its first frame, at the height it had before. It holds one text per message and lives in memory only.
///
/// `@unchecked Sendable`: its stored properties are immutable, and `NSCache` is documented as safe to use from several
/// threads without a lock.
nonisolated final class RenderedMarkdownCache: @unchecked Sendable {
    // MARK: - Types

    private final class Entry {
        let markdown: RenderedMarkdown

        init(_ markdown: RenderedMarkdown) {
            self.markdown = markdown
        }
    }

    // MARK: - Properties

    static let shared = RenderedMarkdownCache()
    static let defaultCostLimit = 16 * 1_024 * 1_024
    /// The longest text, in bytes, that `markdown(for:source:)` renders while the caller waits. Nearly every message is
    /// shorter, and rendering one takes about as long as laying it out.
    static let immediateLimit = 8 * 1_024
    /// Approximate memory of one styled inline text: its runs and its place in the rendered message.
    private static let bytesPerInlineText = 512

    private let storage = NSCache<NSUUID, Entry>()

    // MARK: - Init

    init(costLimit: Int = RenderedMarkdownCache.defaultCostLimit) {
        storage.totalCostLimit = costLimit
    }

    // MARK: - Public

    /// The rendered `source` when it is what the message was last rendered from.
    func cachedMarkdown(for messageID: UUID, source: String) -> RenderedMarkdown? {
        guard let markdown = storage.object(forKey: messageID as NSUUID)?.markdown, markdown.source == source else {
            return nil
        }
        return markdown
    }

    /// The rendered `source`, rendering it now if it has to be. `nil` for a text too long to wait for, which the
    /// caller renders off the main actor and inserts.
    func markdown(for messageID: UUID, source: String) -> RenderedMarkdown? {
        if let cached = cachedMarkdown(for: messageID, source: source) { return cached }
        guard source.utf8.count <= Self.immediateLimit else { return nil }
        let markdown = MarkdownParser.render(source)
        insert(markdown, for: messageID)
        return markdown
    }

    func insert(_ markdown: RenderedMarkdown, for messageID: UUID) {
        // The text is held three times: as the source, in the blocks, and styled.
        let cost = markdown.source.utf8.count * 3 + markdown.inlineContent.count * Self.bytesPerInlineText
        storage.setObject(Entry(markdown), forKey: messageID as NSUUID, cost: cost)
    }
}

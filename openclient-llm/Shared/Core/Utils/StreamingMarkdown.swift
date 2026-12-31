//
//  StreamingMarkdown.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// A reply being written, split into the blocks that are finished, which are rendered as they finish, and the text
/// after them, which can still turn into anything.
///
/// A block is finished once a blank line or the end of its code fence follows it. The parser reads line by line and
/// ends every other block at a blank line, so the finished blocks are what the whole reply will render to. Paragraphs
/// are the exception: the parser joins those that follow each other into one block, which is rendered again whenever
/// one is added. Footnotes are numbered across the whole reply, so nothing is finished from the first one on.
final class StreamingMarkdown {
    // MARK: - Types

    struct Content: Equatable {
        var finished = RenderedMarkdown.empty
        var tail = ""
    }

    // MARK: - Properties

    private(set) var content = Content()
    private var source = ""
    /// The finished blocks that text to come cannot add to, and where the text after them starts.
    private var closed = RenderedMarkdown.empty
    private var closedEnd = 0
    /// Where the text starts that was not finished before.
    private var tailStart = 0

    // MARK: - Public

    /// The reply as of `source`. Text that was only added to costs as much as the tail is long.
    func update(with source: String) -> Content {
        if !source.utf8.starts(with: self.source.utf8) { reset() }
        guard source.utf8.count != self.source.utf8.count else { return content }
        self.source = source
        let scan = Scan(source.utf8[index(tailStart)...])
        guard let cut = scan.cut else {
            content.tail = text(from: tailStart)
            return content
        }
        let added = MarkdownParser.render(text(from: closedEnd, to: cut.end))
        content.finished = joined(added, source: text(from: 0, to: cut.end))
        // A fence that ends the text so far is finished, but the rest of its line is still to come.
        guard let next = cut.next else {
            content.tail = ""
            return content
        }
        tailStart = offset(of: next)
        content.tail = text(from: tailStart)
        if case .text = added.blocks.last { return content }
        closed = content.finished
        closedEnd = tailStart
        return content
    }

    /// The whole reply once it is complete, reusing its finished blocks. `nil` when it is not the reply that was
    /// streamed, or has to be rendered as a whole.
    func finish(with source: String) -> RenderedMarkdown? {
        guard !closed.blocks.isEmpty, source.utf8.starts(with: self.source.utf8) else { return nil }
        _ = update(with: source)
        guard Scan(source.utf8[index(tailStart)...]).isSplittable else { return nil }
        return joined(MarkdownParser.render(text(from: closedEnd)), source: source)
    }

    // MARK: - Private

    private func reset() {
        content = Content()
        source = ""
        closed = .empty
        closedEnd = 0
        tailStart = 0
    }

    private func joined(_ added: RenderedMarkdown, source: String) -> RenderedMarkdown {
        RenderedMarkdown(
            source: source,
            blocks: closed.blocks + added.blocks,
            inlineContent: closed.inlineContent.merging(added.inlineContent) { first, _ in first }
        )
    }

    private func index(_ offset: Int) -> String.Index {
        source.utf8.index(source.startIndex, offsetBy: offset)
    }

    private func offset(of index: String.Index) -> Int {
        source.utf8.distance(from: source.startIndex, to: index)
    }

    private func text(from start: Int, to end: String.Index? = nil) -> String {
        String(source[index(start)..<(end ?? source.endIndex)])
    }
}

// MARK: - Scan

/// Finds the end of the last finished block in a text that starts outside any block.
private struct Scan {
    struct Cut {
        let end: String.Index
        /// The start of the following line, `nil` when there is none yet.
        let next: String.Index?
    }

    private(set) var cut: Cut?
    /// Whether all of the text can be rendered in parts.
    private(set) var isSplittable = true

    init(_ text: Substring.UTF8View) {
        var isInFence = false
        var blockEnd: String.Index?
        for line in text.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
            let next = line.endIndex < text.endIndex ? text.index(after: line.endIndex) : nil
            let isFence = line.starts(with: "```".utf8)
            if line.contains(UInt8(ascii: "\r")) {
                // The parser does not end a line there in the same way.
                isSplittable = false
                return
            } else if isInFence {
                guard isFence else { continue }
                isInFence = false
                cut = Cut(end: line.endIndex, next: next)
            } else if isFence {
                isInFence = true
                blockEnd = nil
            } else if line.allSatisfy({ $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\t") }) {
                // The rest of a blank line may still make it another one.
                if let end = blockEnd, next != nil { cut = Cut(end: end, next: text.index(after: end)) }
                blockEnd = nil
            } else if Self.mentionsFootnote(line) {
                isSplittable = false
                return
            } else {
                blockEnd = line.endIndex
            }
        }
    }

    private static func mentionsFootnote(_ line: Substring.UTF8View) -> Bool {
        zip(line, line.dropFirst()).contains { $0 == UInt8(ascii: "[") && $1 == UInt8(ascii: "^") }
    }
}

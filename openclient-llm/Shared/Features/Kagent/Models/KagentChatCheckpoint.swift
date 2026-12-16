//
//  KagentChatCheckpoint.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - KagentChatCheckpoint

/// A reply in which the agent's harness compacted its context: a summary that stands in for
/// earlier messages, followed by a `<compaction_info>` block the harness wrote for the model. The
/// block is for the model, not the reader, so the chat shows the checkpoint folded, with the
/// summary on demand, instead of the block's markup.
nonisolated struct KagentChatCheckpoint: Equatable, Sendable {
    /// The tag a Crush harness closes its compaction summary with.
    static let tag = "compaction_info"

    let id: String
    /// The reply without the block: the summary the agent works from after the checkpoint.
    let summary: String
    /// How many earlier messages the summary replaced, when the harness said.
    let replacedMessageCount: Int?
    let sentAt: Date?
    let usage: TokenUsage?

    /// The checkpoint an agent reply is, or `nil` for any other reply.
    init?(id: String, text: String, sentAt: Date? = nil, usage: TokenUsage? = nil) {
        guard let marker = KagentHarnessMarker.extract(Self.tag, from: text) else { return nil }
        self.id = id
        summary = marker.remainder
        let replaced = marker.attributes["replaced_messages"].flatMap { Int($0) }
        replacedMessageCount = replaced.flatMap { $0 > 0 ? $0 : nil }
        self.sentAt = sentAt
        self.usage = usage
    }
}

// MARK: - KagentHarnessMarker

/// A block of tag-shaped text an agent's harness writes into a reply for the model rather than
/// for the reader. Only the tags the chat asks for by name are recognized: agents write HTML, XML,
/// and tags of their own in ordinary replies, so any other tag stays visible as the agent wrote it.
nonisolated struct KagentHarnessMarker: Equatable, Sendable {
    /// The opening tag's attributes, by name.
    let attributes: [String: String]
    /// The text around the block, trimmed.
    let remainder: String

    /// The first complete `<tag …>…</tag>` block of `text` whose opening tag starts a line outside
    /// a fenced code block, or `nil` when there is none. A block whose end has not arrived yet is
    /// not one: the text shows as written until it does.
    static func extract(_ tag: String, from text: String) -> KagentHarnessMarker? {
        let opening = "<\(tag)"
        let closing = "</\(tag)>"
        var searchStart = text.startIndex
        while let openRange = text.range(of: opening, range: searchStart..<text.endIndex) {
            searchStart = openRange.upperBound
            guard let next = text[openRange.upperBound...].first, next == ">" || next.isWhitespace,
                  startsLine(at: openRange.lowerBound, in: text),
                  !isInsideCodeFence(text[..<openRange.lowerBound]) else { continue }
            guard let tagEnd = text[openRange.upperBound...].firstIndex(of: ">"),
                  let closeRange = text.range(of: closing, range: tagEnd..<text.endIndex) else { return nil }
            let remainder = String(text[..<openRange.lowerBound]) + String(text[closeRange.upperBound...])
            return KagentHarnessMarker(
                attributes: attributes(in: String(text[openRange.upperBound..<tagEnd])),
                remainder: remainder.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return nil
    }

    // MARK: - Private

    /// Whether only spaces or tabs stand between the line's start and `index`.
    private static func startsLine(at index: String.Index, in text: String) -> Bool {
        var cursor = index
        while cursor > text.startIndex {
            let previous = text.index(before: cursor)
            if text[previous].isNewline { return true }
            guard text[previous] == " " || text[previous] == "\t" else { return false }
            cursor = previous
        }
        return true
    }

    /// Whether a code fence opened in `prefix` is still open at its end.
    private static func isInsideCodeFence(_ prefix: Substring) -> Bool {
        var fence: String?
        for line in prefix.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.drop { $0 == " " }
            guard let marker = ["```", "~~~"].first(where: { trimmed.hasPrefix($0) }) else { continue }
            if fence == nil {
                fence = marker
            } else if fence == marker {
                fence = nil
            }
        }
        return fence != nil
    }

    private static func attributes(in openingTag: String) -> [String: String] {
        let pattern = #"([A-Za-z_][\w.-]*)\s*=\s*"([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let range = NSRange(openingTag.startIndex..., in: openingTag)
        var attributes: [String: String] = [:]
        for match in regex.matches(in: openingTag, range: range) {
            guard let name = Range(match.range(at: 1), in: openingTag),
                  let value = Range(match.range(at: 2), in: openingTag) else { continue }
            attributes[String(openingTag[name])] = String(openingTag[value])
        }
        return attributes
    }
}

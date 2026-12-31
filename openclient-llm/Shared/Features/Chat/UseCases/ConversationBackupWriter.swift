//
//  ConversationBackupWriter.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Writes a `ConversationExportDocument` to a file one attachment at a time.
///
/// The file is the one `ExportConversationsUseCase` encodes, byte for byte, but no more than one attachment is in
/// memory at once. Each part is encoded with a marker where the next one goes, and written in two halves around it.
nonisolated struct ConversationBackupWriter: Sendable {
    // MARK: - Supporting Types

    /// The document without its chats, which `conversations` only marks the place of.
    private struct Envelope: Encodable {
        let format: String
        let version: Int
        let exportedAt: Date
        let conversations: [String]
        let folders: [ConversationFolder]?
        let memberships: [ConversationFolderMembership]?
        let agentBindings: [ConversationAgentBinding]?

        init(_ document: ConversationExportDocument, conversations: [String]) {
            format = document.format
            version = document.version
            exportedAt = document.exportedAt
            self.conversations = conversations
            folders = document.folders
            memberships = document.memberships
            agentBindings = document.agentBindings
        }
    }

    /// A chat whose attachments are only marked.
    private struct Entry: Encodable {
        let conversation: Conversation
        let attachments: [String]
    }

    /// An encoded value, cut where its marker was.
    private struct Halves {
        let before: Data
        let after: Data
    }

    /// Reports a fraction only when it moved by a percent.
    private struct Progress {
        let total: Int
        let report: @Sendable (Double) -> Void
        private var done = 0
        private var reportedPercent = 0

        init(total: Int, report: @escaping @Sendable (Double) -> Void) {
            self.total = total
            self.report = report
        }

        mutating func advance() {
            done += 1
            let percent = done * 100 / total
            guard percent > reportedPercent else { return }
            reportedPercent = percent
            report(Double(percent) / 100)
        }
    }

    // MARK: - Properties

    /// A multiple of three, so that the pieces of an attachment join into one base64 string.
    private static let chunkSize = 3 * 256 * 1_024
    private static let entryIndent = 4
    private static let attachmentIndent = 8

    private let attachmentRepository: AttachmentRepositoryProtocol
    private let encoder = ExportConversationsUseCase.makeEncoder()
    private let marker = UUID().uuidString

    // MARK: - Init

    init(attachmentRepository: AttachmentRepositoryProtocol = AttachmentRepository()) {
        self.attachmentRepository = attachmentRepository
    }

    // MARK: - Public

    /// Throws `CancellationError` when the task was cancelled. The caller removes the file after any error.
    func write(
        _ conversations: [Conversation],
        organization: ConversationFolderSnapshot,
        agentBindings: [ConversationAgentBinding],
        exportedAt: Date = Date(),
        to file: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) throws {
        try conversations.forEach { try $0.validateContextMetadata() }
        let document = ConversationExportDocument(
            exportedAt: exportedAt,
            conversations: conversations.map { .init(conversation: $0, attachments: []) },
            organization: organization,
            agentBindings: agentBindings
        )
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }

        let envelope = try halves(of: Envelope(document, conversations: conversations.isEmpty ? [] : [marker]))
        try handle.write(contentsOf: envelope.before)
        let attachmentCount = conversations.flatMap(\.messages).reduce(0) { $0 + $1.attachments.count }
        var progress = Progress(total: max(conversations.count + attachmentCount, 1), report: onProgress)
        for (index, conversation) in conversations.enumerated() {
            try Task.checkCancellation()
            if index > 0 { try handle.write(contentsOf: separator(indent: Self.entryIndent)) }
            try write(conversation, to: handle, progress: &progress)
            progress.advance()
        }
        try handle.write(contentsOf: envelope.after)
        try Task.checkCancellation()
    }
}

// MARK: - Private

nonisolated extension ConversationBackupWriter {
    private func write(_ conversation: Conversation, to handle: FileHandle, progress: inout Progress) throws {
        var entry: Halves?
        for message in conversation.messages {
            for attachment in message.attachments {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let data = attachmentRepository.exportedData(for: attachment) else { return }
                    if entry == nil {
                        let opened = try halves(
                            of: Entry(conversation: conversation, attachments: [marker]), indent: Self.entryIndent
                        )
                        try handle.write(contentsOf: opened.before)
                        entry = opened
                    } else {
                        try handle.write(contentsOf: separator(indent: Self.attachmentIndent))
                    }
                    try write(data, messageId: message.id, attachmentId: attachment.id, to: handle)
                }
                progress.advance()
            }
        }
        let rest = try entry?.after
            ?? halves(of: Entry(conversation: conversation, attachments: []), indent: Self.entryIndent).before
        try handle.write(contentsOf: rest)
    }

    private func write(_ data: Data, messageId: UUID, attachmentId: UUID, to handle: FileHandle) throws {
        let payload = try halves(
            of: ConversationExportDocument.ExportedAttachment(
                messageId: messageId, attachmentId: attachmentId, data: marker
            ),
            indent: Self.attachmentIndent
        )
        let quote = Data("\"".utf8)
        try handle.write(contentsOf: payload.before + quote)
        for start in stride(from: data.startIndex, to: data.endIndex, by: Self.chunkSize) {
            try Task.checkCancellation()
            let chunk = data[start..<min(start + Self.chunkSize, data.endIndex)]
            // The encoder escapes the slashes of base64. Only its quotes are left out.
            try handle.write(contentsOf: encoder.encode(chunk.base64EncodedString()).dropFirst().dropLast())
        }
        try handle.write(contentsOf: quote + payload.after)
    }

    /// The encoded value before and after its marker. All of it is `before` when the marker is not in it.
    private func halves(of value: some Encodable, indent: Int = 0) throws -> Halves {
        let data = indented(try encoder.encode(value), by: indent)
        guard let range = data.range(of: Data("\"\(marker)\"".utf8)) else { return Halves(before: data, after: Data()) }
        return Halves(before: data[..<range.lowerBound], after: data[range.upperBound...])
    }

    private func separator(indent: Int) -> Data {
        Data((",\n" + String(repeating: " ", count: indent)).utf8)
    }

    /// Moves an encoded value to the depth it has in the document. A JSON string has no raw line break, so each one
    /// here is layout. The encoder leaves the blank line of an empty array without spaces.
    private func indented(_ data: Data, by count: Int) -> Data {
        guard count > 0 else { return data }
        let lineBreak = UInt8(ascii: "\n")
        let spaces = Data(repeating: UInt8(ascii: " "), count: count)
        var result = Data(capacity: data.count)
        var rest = data[...]
        while let index = rest.firstIndex(of: lineBreak) {
            result.append(rest[...index])
            rest = rest[(index + 1)...]
            if rest.first != lineBreak { result.append(spaces) }
        }
        result.append(rest)
        return result
    }
}

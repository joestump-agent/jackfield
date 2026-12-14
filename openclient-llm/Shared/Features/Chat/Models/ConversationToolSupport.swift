//
//  ConversationToolSupport.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Arguments

nonisolated enum ConversationToolArgument: Decodable {
    case text(String)
    case number(Int)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intValue = try? container.decode(Int.self) {
            self = .number(intValue)
        } else {
            self = .text(try container.decode(String.self))
        }
    }

    var text: String? {
        switch self {
        case .text(let value): value
        case .number: nil
        }
    }

    var number: Int? {
        switch self {
        case .text: nil
        case .number(let value): value
        }
    }
}

nonisolated enum ConversationToolSupport {
    static let invalidArgumentsMessage = """
        The tool arguments are not a valid JSON object of strings and integers. \
        Call the tool again with valid arguments or answer without it.
        """
    static let maximumOutputCharacters = 12_000
    static let limitDescription = "Maximum results to return, from 1 to \(ConversationHistoryUseCase.maximumLimit)."
    static let truncationNotice = "The result was truncated. Narrow the request to see more."

    static func object(from arguments: String) -> [String: ConversationToolArgument]? {
        guard let data = arguments.data(using: .utf8),
              let object = try? JSONDecoder().decode([String: ConversationToolArgument].self, from: data) else {
            return nil
        }
        return object
    }

    static func page(defaultLimit: Int, in object: [String: ConversationToolArgument]) -> (limit: Int, offset: Int) {
        (object["limit"]?.number ?? defaultLimit, max(0, object["offset"]?.number ?? 0))
    }

    static func pageText(_ page: ConversationHistoryPage, emptyMessage: String) -> String {
        guard !page.summaries.isEmpty else { return emptyMessage }
        var lines = [
            "\(page.total) conversation(s) found. Showing \(page.offset + 1) to \(page.offset + page.summaries.count)."
        ]
        for (index, summary) in page.summaries.enumerated() {
            lines.append("\(page.offset + index + 1). [\(summary.id.uuidString)] \(entry(summary, page: page))")
        }
        return bounded(lines)
    }

    static func messagesText(_ page: ConversationMessagesPage) -> String {
        var lines = ["Conversation: \(title(page.title))"]
        for (index, message) in page.messages.enumerated() {
            lines.append("[\(page.offset + index + 1)] \(speaker(message.role)) (\(dateText(message.timestamp))):")
            lines.append(message.content)
        }
        if page.hasMore {
            lines.append(
                "Earlier messages are not shown. Call get_conversation again with offset "
                + "\(page.offset + page.messages.count)."
            )
        }
        return bounded(lines)
    }

    static func conversationID(in object: [String: ConversationToolArgument]) -> UUID? {
        object["conversation_id"]?.text.flatMap(UUID.init(uuidString:))
    }

    private static func entry(_ summary: ConversationSummary, page: ConversationHistoryPage) -> String {
        var entry = "\(title(summary.title)) (\(dateText(summary.updatedAt))), \(summary.messageCount) messages"
        if summary.isPinned { entry += ", pinned" }
        if !summary.tagNames.isEmpty { entry += ", tags: \(summary.tagNames.joined(separator: ", "))" }
        if let snippet = page.matchSnippets[summary.id] { entry += "\n   Match: \(snippet)" }
        return entry
    }

    private static func title(_ value: String) -> String {
        value.isEmpty ? "Untitled" : value
    }

    private static func speaker(_ role: ChatMessage.Role) -> String {
        role == .user ? "User" : "Assistant"
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.timeZone = .current
        formatter.dateFormat = "MMM d, yyyy, HH:mm"
        return formatter.string(from: date)
    }

    private static func bounded(_ lines: [String]) -> String {
        var kept: [String] = []
        var length = 0
        for line in lines {
            let lineLength = line.utf8.count + 1
            guard length + lineLength <= maximumOutputCharacters else { break }
            kept.append(line)
            length += lineLength
        }
        if kept.count < lines.count {
            kept.append(truncationNotice)
        }
        return kept.joined(separator: "\n")
    }
}

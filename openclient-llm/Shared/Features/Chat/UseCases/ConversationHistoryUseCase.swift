//
//  ConversationHistoryUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Models

nonisolated struct ConversationSummary: Equatable, Sendable {
    let id: UUID
    let title: String
    let updatedAt: Date
    let messageCount: Int
    let tagNames: [String]
    let isPinned: Bool
}

nonisolated struct ConversationHistoryPage: Equatable, Sendable {
    let summaries: [ConversationSummary]
    let matchSnippets: [UUID: String]
    let total: Int
    let offset: Int
    let hasMore: Bool
}

nonisolated struct ConversationMessageRecord: Equatable, Sendable {
    let role: ChatMessage.Role
    let content: String
    let timestamp: Date
}

nonisolated struct ConversationMessagesPage: Equatable, Sendable {
    let conversationId: UUID
    let title: String
    let messages: [ConversationMessageRecord]
    let total: Int
    let offset: Int
    let hasMore: Bool
}

// MARK: - Protocol

protocol ConversationHistoryUseCaseProtocol: Sendable {
    func listConversations(limit: Int, offset: Int) async throws -> ConversationHistoryPage
    func searchConversations(query: String, limit: Int, offset: Int) async throws -> ConversationHistoryPage
    func messages(conversationID: UUID, limit: Int, offset: Int) async throws -> ConversationMessagesPage?
}

// MARK: - UseCase

struct ConversationHistoryUseCase: ConversationHistoryUseCaseProtocol {
    // MARK: - Properties

    nonisolated static let defaultLimit = 20
    nonisolated static let maximumLimit = 50
    nonisolated static let maximumMessageCharacters = 4_000
    nonisolated static let snippetCharacters = 160

    private let loadConversationsUseCase: LoadConversationsUseCaseProtocol

    // MARK: - Init

    init(loadConversationsUseCase: LoadConversationsUseCaseProtocol = LoadConversationsUseCase()) {
        self.loadConversationsUseCase = loadConversationsUseCase
    }

    // MARK: - Execute

    func listConversations(limit: Int, offset: Int) async throws -> ConversationHistoryPage {
        try await page(matching: nil, limit: limit, offset: offset)
    }

    func searchConversations(query: String, limit: Int, offset: Int) async throws -> ConversationHistoryPage {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            return ConversationHistoryPage(summaries: [], matchSnippets: [:], total: 0, offset: 0, hasMore: false)
        }
        return try await page(matching: trimmedQuery, limit: limit, offset: offset)
    }

    func messages(conversationID: UUID, limit: Int, offset: Int) async throws -> ConversationMessagesPage? {
        try Task.checkCancellation()
        guard let conversation = try await visibleConversations().first(where: { $0.id == conversationID }) else {
            return nil
        }
        return await Self.messagesPage(of: conversation, limit: limit, offset: offset)
    }

    // MARK: - Private

    @concurrent
    private nonisolated static func messagesPage(
        of conversation: Conversation, limit: Int, offset: Int
    ) async -> ConversationMessagesPage {
        let visible = visibleMessages(in: conversation)
        let pageOffset = max(0, offset)
        let pageLimit = min(max(1, limit), maximumLimit)
        let page = Array(visible.dropFirst(pageOffset).prefix(pageLimit))
        return ConversationMessagesPage(
            conversationId: conversation.id,
            title: conversation.title,
            messages: page,
            total: visible.count,
            offset: pageOffset,
            hasMore: pageOffset + page.count < visible.count
        )
    }

    private func page(matching query: String?, limit: Int, offset: Int) async throws -> ConversationHistoryPage {
        try Task.checkCancellation()
        return try await Self.page(of: visibleConversations(), matching: query, limit: limit, offset: offset)
    }

    /// Reads the chats off the caller's actor: a tool call comes from the main actor, during a turn.
    @concurrent
    private nonisolated static func page(
        of conversations: [Conversation], matching query: String?, limit: Int, offset: Int
    ) async throws -> ConversationHistoryPage {
        let newestFirst = conversations.sorted { $0.updatedAt > $1.updatedAt }
        let matches = try await ConversationTextSearch.matches(
            in: newestFirst
        ) { conversation -> (conversation: Conversation, snippet: String?)? in
            guard let query else { return (conversation, nil) }
            if title(conversation, matches: query) { return (conversation, nil) }
            return messageSnippet(in: conversation, query: query).map { (conversation, $0) }
        }
        let pageOffset = max(0, offset)
        let pageLimit = min(max(1, limit), maximumLimit)
        let page = Array(matches.dropFirst(pageOffset).prefix(pageLimit))
        var snippets: [UUID: String] = [:]
        for (conversation, snippet) in page {
            if let snippet { snippets[conversation.id] = snippet }
        }
        return ConversationHistoryPage(
            summaries: page.map { summary($0.conversation) },
            matchSnippets: snippets,
            total: matches.count,
            offset: pageOffset,
            hasMore: pageOffset + page.count < matches.count
        )
    }

    private func visibleConversations() async throws -> [Conversation] {
        try await loadConversationsUseCase.executeLocally()
    }

    private nonisolated static func summary(_ conversation: Conversation) -> ConversationSummary {
        ConversationSummary(
            id: conversation.id,
            title: conversation.title,
            updatedAt: conversation.updatedAt,
            messageCount: visibleMessages(in: conversation).count,
            tagNames: conversation.tags.map(\.name),
            isPinned: conversation.isPinned
        )
    }

    private nonisolated static func visibleMessages(in conversation: Conversation) -> [ConversationMessageRecord] {
        conversation.messages.compactMap { message in
            guard message.role == .user || message.role == .assistant,
                  message.toolCalls?.isEmpty ?? true,
                  !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return ConversationMessageRecord(
                role: message.role,
                content: String(message.content.prefix(maximumMessageCharacters)),
                timestamp: message.timestamp
            )
        }
    }

    private nonisolated static func title(_ conversation: Conversation, matches query: String) -> Bool {
        conversation.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private nonisolated static func messageSnippet(in conversation: Conversation, query: String) -> String? {
        for message in visibleMessages(in: conversation) where message.role == .user {
            if let range = message.content.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
                return snippet(of: message.content, around: range)
            }
        }
        return nil
    }

    private nonisolated static func snippet(of content: String, around range: Range<String.Index>) -> String {
        let lower = content.index(range.lowerBound, offsetBy: -snippetCharacters / 2, limitedBy: content.startIndex)
            ?? content.startIndex
        let upper = content.index(range.upperBound, offsetBy: snippetCharacters / 2, limitedBy: content.endIndex)
            ?? content.endIndex
        return content[lower..<upper]
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
    }
}

//
//  MockConversationHistoryUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

@testable import openclient_llm

// Safety: Only used within serialized @MainActor test methods.
final class MockConversationHistoryUseCase: ConversationHistoryUseCaseProtocol, @unchecked Sendable {
    // MARK: - Properties

    var listResult: Result<ConversationHistoryPage, Error> = .success(
        ConversationHistoryPage(summaries: [], matchSnippets: [:], total: 0, offset: 0, hasMore: false)
    )
    var searchResult: Result<ConversationHistoryPage, Error> = .success(
        ConversationHistoryPage(summaries: [], matchSnippets: [:], total: 0, offset: 0, hasMore: false)
    )
    var messagesResult: Result<ConversationMessagesPage?, Error> = .success(nil)
    private(set) var listRequests: [(limit: Int, offset: Int)] = []
    private(set) var searchRequests: [(query: String, limit: Int, offset: Int)] = []
    private(set) var messagesRequests: [(conversationID: UUID, limit: Int, offset: Int)] = []

    // MARK: - Execute

    func listConversations(limit: Int, offset: Int) async throws -> ConversationHistoryPage {
        listRequests.append((limit, offset))
        return try listResult.get()
    }

    func searchConversations(query: String, limit: Int, offset: Int) async throws -> ConversationHistoryPage {
        searchRequests.append((query, limit, offset))
        return try searchResult.get()
    }

    func messages(conversationID: UUID, limit: Int, offset: Int) async throws -> ConversationMessagesPage? {
        messagesRequests.append((conversationID, limit, offset))
        return try messagesResult.get()
    }
}

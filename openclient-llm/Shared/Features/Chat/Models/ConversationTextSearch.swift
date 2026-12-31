//
//  ConversationTextSearch.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Reads through the saved chats, for the drawer's search and for the model's conversation-history
/// tools. Each brings its own rule for what matches.
nonisolated enum ConversationTextSearch {
    /// What `match` returns for each chat it accepts, in the order of the chats. A search reads
    /// every message a person keeps, so it runs off the caller's actor and stops at the next chat
    /// once it is cancelled.
    @concurrent
    static func matches<Match: Sendable>(
        in conversations: [Conversation], _ match: @Sendable (Conversation) -> Match?
    ) async throws -> [Match] {
        var matches: [Match] = []
        for conversation in conversations {
            try Task.checkCancellation()
            if let found = match(conversation) { matches.append(found) }
        }
        return matches
    }
}

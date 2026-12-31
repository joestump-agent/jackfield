//
//  A2ATurnEngine+LiveReply.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The row an agent is writing, held apart from the rest of the transcript as a model chat holds its reply.
///
/// The live row is the last one while a turn runs: a reply, or thinking nothing has followed yet. Text that adds to it
/// goes into `storedBlocks`, so every reader of the rows finds it there, and into `liveReply`, which is all that draws
/// it. Any other change goes through `blocks`, which announces it and hands the text so far to the transcript.
extension A2ATurnEngine {
    /// Adds text to the live row.
    /// - returns: Whether that is all the text changes. When it is not, nothing was done, and the text has to be shown
    ///   through `blocks`.
    func growLiveReply(with update: AgentTextBatch.Update) -> Bool {
        guard liveReply.itemID != nil, let index = storedBlocks.indices.last,
              storedBlocks[index].id == update.blockID else { return false }
        let existing: String
        switch storedBlocks[index] {
        case .thought(_, let text) where update.isThought: existing = text
        case .agentText(_, let text, true, _, _) where !update.isThought: existing = text
        default: return false
        }
        guard let addition = update.addition(to: existing) else { return false }
        guard !addition.isEmpty else { return true }
        storedBlocks[index].appendText(addition)
        liveReply.append([.token(addition)])
        return true
    }

    /// Matches the live reply to the rows: the last one while the agent writes it, and none otherwise.
    func settleLiveReply() {
        guard isTurnActive, let last = storedBlocks.last else {
            return liveReply.settle(itemID: nil, text: ChatLiveReply.Text())
        }
        switch last {
        case .agentText(let id, let text, true, _, _):
            let thought = self.thought(endingBefore: storedBlocks.count - 1)
            liveReply.settle(itemID: id, text: ChatLiveReply.Text(content: text, reasoning: thought?.text))
        case .thought:
            let thought = self.thought(endingBefore: storedBlocks.count)
            liveReply.settle(itemID: thought?.id, text: ChatLiveReply.Text(content: thought?.text ?? ""))
        case .agentText, .userMessage, .tool, .a2ui, .notice:
            liveReply.settle(itemID: nil, text: ChatLiveReply.Text())
        }
    }

    /// The stretch of thinking that ends before a row, named and joined as `AgentChatFeed` shows it.
    private func thought(endingBefore end: Int) -> (id: String, text: String)? {
        var parts: [(id: String, text: String)] = []
        for block in storedBlocks[..<end].reversed() {
            guard case .thought(let id, let text) = block else { break }
            parts.append((id, text))
        }
        guard let first = parts.last else { return nil }
        return (first.id, parts.reversed().map(\.text).joined(separator: AgentChatFeed.thoughtSeparator))
    }
}

private extension AgentTextBatch.Update {
    /// What the update adds to a row that holds `existing`, `nil` when it changes what is already there. An agent that
    /// sends the whole reply each time mostly only adds to it.
    func addition(to existing: String) -> String? {
        guard isWhole else { return text }
        guard text.utf8.starts(with: existing.utf8) else { return nil }
        return String(Substring(text.utf8.dropFirst(existing.utf8.count)))
    }
}

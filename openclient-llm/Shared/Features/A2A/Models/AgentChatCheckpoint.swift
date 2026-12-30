//
//  AgentChatCheckpoint.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - AgentChatCheckpoint

/// A reply in which the agent's harness compacted its context: a summary that stands in for
/// earlier messages, followed by a `<compaction_info>` block the harness wrote for the model. The
/// block is for the model, not the reader, so the chat shows the checkpoint folded, with the
/// summary on demand, instead of the block's markup.
nonisolated struct AgentChatCheckpoint: Equatable, Sendable {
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

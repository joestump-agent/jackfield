//
//  AgentChatTranscriptBuilder.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// An agent chat's rows as the transcript draws them.
struct AgentChatTranscript: Equatable {
    var items: [ChatTranscriptItem<AgentChatMessage>]
    /// Whether the rows hold still for a reader who scrolls, so none of them reads the live reply.
    var isFrozen = false

    /// The rows as they are now, with the text the live reply has.
    func frozen(with reply: ChatLiveReply.Snapshot) -> AgentChatTranscript {
        AgentChatTranscript(items: items.map { $0.id == reply.itemID ? $0.showing(reply.text) : $0 }, isFrozen: true)
    }
}

private extension ChatTranscriptItem<AgentChatMessage> {
    func showing(_ text: ChatLiveReply.Text) -> Self {
        switch self {
        case .message(let id, .block(.agentText(let blockID, _, let isStreaming, let sentAt, let usage), _), let opens):
            .message(
                id: id,
                .block(
                    .agentText(
                        id: blockID, text: text.content, isStreaming: isStreaming, sentAt: sentAt, usage: usage
                    ),
                    reasoning: text.reasoning
                ),
                opensWithActivity: opens
            )
        case .thinking(let id, _, let isActive):
            .thinking(id: id, text: text.content, isActive: isActive)
        case .message, .round, .notice:
            self
        }
    }
}

// MARK: - AgentChatTranscriptBuilder

/// Builds an agent chat's rows from its blocks, and keeps them until one of their sources changes. Text streamed into
/// the live row is not such a change until something else is.
final class AgentChatTranscriptBuilder {
    // MARK: - Properties

    /// Everything the rows are built from.
    struct Source: Equatable {
        let blocks: [AgentChatBlock]
        let isTurnActive: Bool
        let showsDebugDetails: Bool
    }

    /// How many times the rows were built rather than reused.
    private(set) var buildCount = 0
    /// How many replies were searched for a checkpoint.
    private(set) var checkpointSearchCount = 0

    private let callStates = AgentToolCallStateCache()
    private var built: (source: Source, transcript: AgentChatTranscript)?
    private var pinned: (blocks: [AgentChatBlock], list: ChatTodoList?)?
    /// What the search of each finished reply found, by row id.
    private var searches: [String: (block: AgentChatBlock, checkpoint: AgentChatCheckpoint?)] = [:]

    // MARK: - Build

    func transcript(for source: Source) -> AgentChatTranscript {
        // Unchanged arrays share their storage, which makes comparing them immediate however long the chat is.
        if let built, built.source == source { return built.transcript }
        buildCount += 1
        var kept: [String: (block: AgentChatBlock, checkpoint: AgentChatCheckpoint?)] = [:]
        let items = callStates.pass {
            AgentChatFeed.transcriptItems(
                for: source.blocks,
                isTurnActive: source.isTurnActive,
                showsDebugDetails: source.showsDebugDetails,
                callStates: callStates,
                checkpoint: { block in
                    let search = self.search(block)
                    kept[block.id] = search
                    return search.checkpoint
                }
            )
        }
        searches = kept
        let transcript = AgentChatTranscript(items: items)
        built = (source, transcript)
        return transcript
    }

    /// The checklist pinned above the composer.
    func todoList(for blocks: [AgentChatBlock]) -> ChatTodoList? {
        if let pinned, pinned.blocks == blocks { return pinned.list }
        let list = ChatTodoList.current(blocks: blocks, callStates: callStates)
        pinned = (blocks, list)
        return list
    }

    // MARK: - Private

    private func search(_ block: AgentChatBlock) -> (block: AgentChatBlock, checkpoint: AgentChatCheckpoint?) {
        if let search = searches[block.id], search.block == block { return search }
        checkpointSearchCount += 1
        return (block, AgentChatCheckpoint(block: block))
    }
}

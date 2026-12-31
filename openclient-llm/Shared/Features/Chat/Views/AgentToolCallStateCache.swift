//
//  AgentToolCallStateCache.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Keeps the display states of a chat's tool calls from one pass over the transcript to the next. Making a state parses
/// the call's arguments and result, which for a file write is the whole file, and a chat passes over its transcript
/// again with every batch of streamed text.
///
/// A state is reused only while everything it is made from is unchanged, so a call whose result arrives, or whose MCP
/// tool is discovered later, gets a new one. A chat holds one cache, which lives as long as the chat is open.
final class AgentToolCallStateCache {
    // MARK: - Properties

    private struct Entry {
        let source: AgentToolCallState.Source
        let state: AgentToolCallState
    }

    /// The entries by call id. An id can name several calls: some servers number the calls of every round from zero.
    private var entries: [String: [Entry]] = [:]
    /// What the pass under way used, `nil` between passes.
    private var used: [String: [Entry]]?
    /// How many states were made rather than reused.
    private(set) var derivationCount = 0

    // MARK: - States

    func state(for source: AgentToolCallState.Source) -> AgentToolCallState {
        if let entry = used?[source.id]?.first(where: { $0.source == source }) { return entry.state }
        if let entry = entries[source.id]?.first(where: { $0.source == source }) {
            used?[source.id, default: []].append(entry)
            return entry.state
        }
        derivationCount += 1
        let entry = Entry(source: source, state: AgentToolCallState(source))
        if used == nil {
            entries[source.id, default: []].append(entry)
        } else {
            used?[source.id, default: []].append(entry)
        }
        return entry.state
    }

    /// Runs a pass over the whole transcript, then drops the states it did not use: those of calls that are gone, and
    /// those of a call before its result came.
    func pass<Value>(_ build: () -> Value) -> Value {
        used = [:]
        let value = build()
        entries = used ?? [:]
        used = nil
        return value
    }
}

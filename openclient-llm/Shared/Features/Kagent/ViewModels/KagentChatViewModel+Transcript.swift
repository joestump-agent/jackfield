//
//  KagentChatViewModel+Transcript.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension KagentChatViewModel {
    // MARK: - Stream events

    /// Adds what one event of the current turn brought to the transcript.
    func apply(_ event: KagentTurnEvent) {
        switch event {
        case .taskStarted(let id):
            taskID = id
        case .stateChanged:
            break
        case .textAppended(let id, let text):
            let current = blocks.last { $0.id == id }
            if case .agentText(_, let existing, _, _, _) = current {
                setAgentText(id: id, text: existing + text)
            } else {
                setAgentText(id: id, text: text)
            }
        case .textReplaced(let id, let text):
            setAgentText(id: id, text: text)
        case .toolCall(let activity), .toolResult(let activity):
            mergeTool(activity)
        case .usageReported(let usage):
            turnUsage = usage
        case .finished(let state):
            turnOutcome = state
        case .failed(let error):
            turnFailure = error
        }
    }

    // MARK: - Stored transcripts

    /// Replaces the transcript with what the server stored for the session. A user message the
    /// server did not date is shown as read now.
    func load(_ entries: [KagentTranscriptEntry]) {
        let loadedAt = Date()
        blocks = []
        for entry in entries {
            switch entry {
            case .message(let id, let role, let text, let sentAt, let usage):
                switch role {
                case .user:
                    blocks.append(.userMessage(id: id, text: text, sentAt: sentAt ?? loadedAt))
                case .agent:
                    blocks.append(.agentText(id: id, text: text, isStreaming: false, sentAt: sentAt, usage: usage))
                }
            case .tool(let activity):
                mergeTool(activity)
            case .turnEnded(_, let state):
                appendTurnEnded(state)
            case .turnRunning:
                // Not a row: the chat attaches to the run, whose stream shows the rest of the reply.
                break
            }
        }
    }

    // MARK: - Token usage

    /// Puts the turn's usage on the last text the agent wrote in it, where the chat shows it.
    func attachTurnUsage() {
        defer { turnUsage = nil }
        guard let turnUsage else { return }
        for index in blocks.indices.reversed() {
            switch blocks[index] {
            case .userMessage:
                // The turn starts at the user's message: what is above it is another turn's.
                return
            case .agentText(let id, let text, let isStreaming, let sentAt, _):
                blocks[index] = .agentText(
                    id: id, text: text, isStreaming: isStreaming, sentAt: sentAt, usage: turnUsage
                )
                return
            case .tool, .notice:
                continue
            }
        }
    }

    // MARK: - Private

    private func setAgentText(id: String, text: String) {
        // Only the row being written streams: the one before it is done once another starts.
        if let previous = streamingBlockID, previous != id,
           let index = blocks.lastIndex(where: { $0.id == previous }),
           case .agentText(_, let finished, true, let sentAt, let usage) = blocks[index] {
            blocks[index] = .agentText(id: previous, text: finished, isStreaming: false, sentAt: sentAt, usage: usage)
        }
        let block = KagentChatBlock.agentText(id: id, text: text, isStreaming: true)
        if let index = blocks.lastIndex(where: { $0.id == id }) {
            blocks[index] = block
        } else {
            blocks.append(block)
        }
        streamingBlockID = id
    }

    /// Places a tool call or its result. A result joins the call it answers when the agent
    /// correlated them; an uncorrelated result is a row of its own.
    private func mergeTool(_ activity: KagentToolActivity) {
        let key = activity.pairingKey
        let rowIndices = blocks.indices.filter { index in
            if case .tool(let row) = blocks[index] { return row.activity.pairingKey == key }
            return false
        }
        let waitingRow = rowIndices.last { index in
            if case .tool(let row) = blocks[index] { return row.activity.response == nil }
            return false
        }
        if activity.response != nil {
            guard let index = waitingRow, case .tool(var row) = blocks[index] else {
                blocks.append(.tool(KagentChatToolRow(id: activity.id, activity: activity)))
                return
            }
            row.activity.response = activity.response
            blocks[index] = .tool(row)
            return
        }
        // A call for a row still waiting for its result is the same call delivered again.
        if let index = waitingRow, case .tool(var row) = blocks[index] {
            row.activity.arguments = activity.arguments
            blocks[index] = .tool(row)
            return
        }
        blocks.append(.tool(KagentChatToolRow(id: activity.id, activity: activity)))
    }
}

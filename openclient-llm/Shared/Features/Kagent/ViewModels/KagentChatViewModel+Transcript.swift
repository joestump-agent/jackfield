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
        case .textAppended, .textReplaced, .thoughtAppended, .thoughtReplaced:
            applyText(event)
        case .toolCall(let activity), .toolResult(let activity):
            mergeTool(activity)
        case .questionAsked(let request):
            ask(request)
        case .usageReported(let usage):
            turnUsage = usage
        case .statusTimestamp(let date):
            noteActivity(at: date)
        case .finished(let state):
            turnOutcome = state
        case .failed(let error):
            turnFailure = error
        }
    }

    /// Adds text to the row it belongs to: what the agent said, or what it thought.
    private func applyText(_ event: KagentTurnEvent) {
        switch event {
        case .textAppended(let id, let text):
            if case .agentText(_, let existing, _, _, _) = blocks.last(where: { $0.id == id }) {
                setAgentText(id: id, text: existing + text)
            } else {
                setAgentText(id: id, text: text)
            }
        case .textReplaced(let id, let text):
            setAgentText(id: id, text: text)
        case .thoughtAppended(let id, let text):
            if case .thought(_, let existing) = blocks.last(where: { $0.id == id }) {
                setThought(id: id, text: existing + text)
            } else {
                setThought(id: id, text: text)
            }
        case .thoughtReplaced(let id, let text):
            setThought(id: id, text: text)
        default:
            break
        }
    }

    /// Adds a notice that a turn ended in this state, which is how an unfinished run reads.
    func appendTurnEnded(_ state: KagentTurnState) {
        blocks.append(.notice(.turnEnded(id: UUID().uuidString, state: state)))
    }

    /// Adds a notice that says why something went wrong. The text is already localized.
    func appendFailure(_ message: String) {
        blocks.append(.notice(.failure(id: UUID().uuidString, message: message)))
    }

    // MARK: - Stored transcripts

    /// Replaces the transcript with what the server stored for the session. A user message the
    /// server did not date is shown as read now.
    func load(_ entries: [KagentTranscriptEntry]) {
        let loadedAt = Date()
        blocks = []
        resetQuestion()
        for (index, entry) in entries.enumerated() {
            switch entry {
            case .message(let id, let role, let text, let sentAt, let usage):
                switch role {
                case .user:
                    blocks.append(.userMessage(id: id, text: text, sentAt: sentAt ?? loadedAt))
                case .agent:
                    blocks.append(.agentText(id: id, text: text, isStreaming: false, sentAt: sentAt, usage: usage))
                }
            case .thought(let id, let text):
                blocks.append(.thought(id: id, text: text))
            case .tool(let activity):
                mergeTool(activity)
            case .turnEnded(_, let state):
                appendTurnEnded(state)
            case .questionAsked(let request):
                // Only the turn the session ends on still waits: one the conversation went past
                // can no longer be answered in its place.
                if index == entries.count - 1 {
                    ask(request)
                } else {
                    blocks.append(.notice(.questionUnanswered(id: "\(request.id)/unanswered")))
                }
            case .turnRunning:
                // Not a row: the chat attaches to the run, whose stream shows the rest of the reply.
                break
            }
        }
        // Nothing runs in a transcript just read, except the turn that waits for an answer.
        endOpenToolRows(before: pendingQuestion == nil ? nil : lastUserMessageIndex ?? 0)
        // As at a turn's end, a transcript with no rows writes nothing: a copy the device already
        // holds is not emptied by a load that came back bare.
        if !blocks.isEmpty { scheduleMirrorPersistence() }
    }

    /// Marks the calls that never got a result as over, because their turn is. `end` leaves the
    /// rows from that position on alone.
    func endOpenToolRows(before end: Int? = nil) {
        for index in blocks.indices.prefix(end ?? blocks.count) {
            guard case .tool(var row) = blocks[index], row.activity.response == nil,
                  !row.endedWithoutResult else { continue }
            row.endedWithoutResult = true
            blocks[index] = .tool(row)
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
            case .thought, .tool, .notice:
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

    private func setThought(id: String, text: String) {
        if let index = blocks.lastIndex(where: { $0.id == id }) {
            blocks[index] = .thought(id: id, text: text)
        } else {
            blocks.append(.thought(id: id, text: text))
        }
    }

    /// Places a tool call or its result. A result joins the call it answers when the agent
    /// correlated them; an uncorrelated result is a row of its own.
    private func mergeTool(_ activity: KagentToolActivity) {
        // A call or a result already placed is the same one delivered again: a task snapshot
        // repeats what its stream brought, and a resumed turn repeats the turn before it.
        if let index = toolRowIndex(where: { $0.id == activity.id || $0.resultID == activity.id }),
           case .tool(var row) = blocks[index] {
            if activity.response == nil {
                row.activity.arguments = activity.arguments
            } else {
                row.activity.response = activity.response
            }
            blocks[index] = .tool(row)
            return
        }
        let key = activity.pairingKey
        // A call whose turn is over waits for nothing: what comes later is another call's.
        let waitingRow = toolRowIndex {
            $0.activity.pairingKey == key && $0.activity.response == nil && !$0.endedWithoutResult
        }
        if activity.response != nil {
            guard let index = waitingRow, case .tool(var row) = blocks[index] else {
                blocks.append(.tool(KagentChatToolRow(id: activity.id, activity: activity)))
                return
            }
            row.activity.response = activity.response
            row.resultID = activity.id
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

    /// Where the last turn starts.
    private var lastUserMessageIndex: Int? {
        blocks.lastIndex { block in
            if case .userMessage = block { return true }
            return false
        }
    }

    /// The last tool row that matches.
    private func toolRowIndex(where matches: (KagentChatToolRow) -> Bool) -> Int? {
        blocks.lastIndex { block in
            if case .tool(let row) = block { return matches(row) }
            return false
        }
    }
}

// MARK: - Presentation

extension KagentChatViewModel {
    /// Whether the transcript shows no row yet.
    var isEmpty: Bool {
        blocks.isEmpty
    }

    /// What the shared transcript scroll view follows. Another session is another transcript, each user message
    /// starts a response, and every change to the rows is streamed content. A turn caught up in the background starts
    /// no response, so it leaves a reader who scrolled away where they are.
    var scrollSnapshot: ChatScrollState.Snapshot {
        ChatScrollState.Snapshot(
            sessionId: "kagent/\(agent.id)/\(session?.id ?? "new")",
            lastMessageId: blocks.last?.id,
            responseRevision: blocks.reduce(0) { count, block in
                if case .userMessage = block { return count + 1 }
                return count
            },
            streamingRevision: transcriptRevision,
            isStreaming: isTurnActive
        )
    }
}

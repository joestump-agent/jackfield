//
//  A2ATask+TurnBridge.swift
//  openclient-llm
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Stream bridge

extension A2ATask {
    /// Whether the task's history holds the user message sent under this A2A id. A stored message
    /// keeps the id it was sent with, so this is how a chat finds a turn whose stream closed
    /// before any frame named the task it runs as.
    func holds(messageID: String) -> Bool {
        history.contains { message in
            message.role == .user && message.messageID == messageID
        }
    }

    nonisolated static func agentTurnStream(from stream: A2ATurnStream) -> AgentTurnStream {
        AgentTurnStream(cancel: stream.cancel) { continuation in
            // The stream's first event names the task every later id is scoped to.
            var taskID: String?
            for await event in stream.events {
                if case .taskStarted(let id, _) = event, !id.isEmpty { taskID = id }
                for mapped in agentEvents(from: event, taskID: taskID) { continuation.yield(mapped) }
            }
            continuation.finish()
        }
    }

    /// Maps one event of a turn's A2A stream to the feature events the chat shows, with every
    /// artifact or part id as the server gave it. A single A2A event can carry more than one: a
    /// message brings its thinking, its text, a question it waits on and the usage it reported,
    /// and a data part brings a tool call or an A2UI batch.
    nonisolated static func agentEvents(from event: A2ATurnEvent) -> [AgentTurnEvent] {
        agentEvents(from: event, taskID: nil)
    }

    /// Maps one event of a turn's A2A stream to the feature events the chat shows, with every
    /// artifact or part id scoped to the task it runs as through `AgentTranscriptID`, so a stream
    /// and a reloaded task name a row the same. An event that arrives before any frame named the
    /// task keeps the bare id the server gave, as `agentEvents(from:)` does.
    nonisolated static func agentEvents(from event: A2ATurnEvent, taskID: String?) -> [AgentTurnEvent] {
        switch event {
        case .taskStarted(let id, let contextID):
            return [.taskStarted(id: id, contextID: contextID)]
        case .stateChanged(let state):
            return [.stateChanged(agentTurnState(from: state))]
        case .statusTimestamp(let date):
            return [.statusTimestamp(date)]
        case .textAppended(let id, let text):
            return [.textAppended(id: AgentTranscriptID.scoped(id, to: taskID), text: text)]
        case .textReplaced(let id, let text):
            return [.textReplaced(id: AgentTranscriptID.scoped(id, to: taskID), text: text)]
        case .thoughtAppended(let id, let text):
            return [.thoughtAppended(id: AgentTranscriptID.scoped(id, to: taskID), text: text)]
        case .thoughtReplaced(let id, let text):
            return [.thoughtReplaced(id: AgentTranscriptID.scoped(id, to: taskID), text: text)]
        case .toolCall(let activity):
            return [.toolCall(AgentTranscriptID.scoped(activity, to: taskID))]
        case .toolResult(let activity):
            return [.toolResult(AgentTranscriptID.scoped(activity, to: taskID))]
        case .a2ui(let batch):
            return [.a2ui(AgentTranscriptID.scoped(batch, to: taskID))]
        case .part(let id, let part):
            return partEvents(id: AgentTranscriptID.scoped(id, to: taskID), part: part)
        case .message(let message):
            return messageEvents(message: message, taskID: taskID)
        case .questionAsked(let request):
            return [.questionAsked(request)]
        case .usageReported(let usage):
            return [.usageReported(usage)]
        case .finished(let state):
            return [.finished(endedTurnState(from: state))]
        case .failed(let error):
            return [.failed(agentTurnError(from: error))]
        }
    }

    /// The feature events one stream part carries: a tool call or its result, and an A2UI batch.
    nonisolated private static func partEvents(id: String, part: A2APart) -> [AgentTurnEvent] {
        var events: [AgentTurnEvent] = []
        // The mapper reads a tool call the same way for the stream and for a reloaded task, so the
        // two never disagree about which parts are calls or about `ask_user`'s waiting result.
        if let activity = KagentTurnEventMapper.toolActivity(part, id: id) {
            events.append(activity.response == nil ? .toolCall(activity) : .toolResult(activity))
        }
        if KagentTurnEventMapper.isA2UI(part) {
            let messages = KagentTurnEventMapper.a2uiMessages(in: part)
            if !messages.isEmpty {
                let batch = A2UIBatch(
                    id: id,
                    messages: messages,
                    surfaceIDs: messages.compactMap {
                        KagentTurnEventMapper.surfaceID(in: $0, named: KagentTurnEventMapper.createSurfaceKey)
                    },
                    deletedSurfaceIDs: messages.compactMap {
                        KagentTurnEventMapper.surfaceID(in: $0, named: KagentTurnEventMapper.deleteSurfaceKey)
                    }
                )
                events.append(.a2ui(batch))
            }
        }
        return events
    }

    /// The feature events one stream message carries: its thinking, its text, a question it waits
    /// on, and the usage it reported.
    nonisolated private static func messageEvents(message: A2AMessage, taskID: String?) -> [AgentTurnEvent] {
        // The chat shows what the user sent as its own row, and a task snapshot repeats that
        // message in its history: a user message here would render a second row, as the agent's.
        guard message.role != .user else { return [] }
        var events: [AgentTurnEvent] = []
        let id = message.messageID
        let thought = KagentTurnEventMapper.thoughtText(of: message.parts)
        if !thought.isEmpty {
            events.append(
                .thoughtReplaced(id: KagentTurnEventMapper.thoughtID(forArtifact: id, taskID: taskID), text: thought)
            )
        }
        let text = KagentTurnEventMapper.text(of: message.parts)
        if !text.isEmpty {
            events.append(.textReplaced(id: AgentTranscriptID.scoped(id, to: taskID), text: text))
        }
        let requestTaskID = message.taskID.isEmpty ? id : message.taskID
        if let request = KagentTurnEventMapper.questionRequest(in: message, taskID: requestTaskID) {
            events.append(.questionAsked(request))
        }
        let usage = KagentTurnEventMapper.taskUsage(in: message.metadata)
            ?? KagentTurnEventMapper.artifactUsage(in: message.metadata)
        if let usage {
            events.append(.usageReported(usage))
        }
        return events
    }

    /// How the end of a stream reads. A settled task ended its turn in that state; a stream that
    /// closed while the task was still going, which the client reports in the state the task was
    /// last seen in, cut the turn off, so the chat catches up on the run instead of reading the
    /// turn as over.
    nonisolated static func endedTurnState(from state: A2ATaskState) -> AgentTurnState {
        let turnState = agentTurnState(from: state)
        return turnState.isRunning ? .interrupted : turnState
    }
    nonisolated static func agentTurnState(from state: A2ATaskState) -> AgentTurnState {
        switch state {
        case .submitted: .submitted
        case .working: .working
        case .completed: .completed
        case .failed: .failed
        case .canceled: .cancelled
        case .inputRequired: .inputRequired
        case .authRequired: .authRequired
        case .rejected: .rejected
        case .unspecified: .unknown
        }
    }

    nonisolated private static func agentTurnError(from error: A2AError) -> AgentChatError {
        AgentChatError(error)
    }
}

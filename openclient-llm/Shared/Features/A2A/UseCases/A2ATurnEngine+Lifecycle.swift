//
//  A2ATurnEngine+Lifecycle.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension A2ATurnEngine {
    // MARK: - Turn lifecycle

    /// Shows a turn's events as they arrive, until its stream ends or the chat moves on from it.
    /// The engine stays alive for as long as the turn streams; Stop, leaving the turn, and a turn
    /// that ends release it.
    func follow(
        _ turn: AgentTurnStream, for generation: Int,
        into continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        guard turnGeneration == generation, !Task.isCancelled else {
            turn.cancel()
            turnDidEnd(for: generation)
            return
        }
        activeTurn = turn
        // A turn being stopped is followed only until a frame names the task to stop.
        if !isCancelRequested { phase = .streaming }
        onTurnBeganStreaming?()
        startStreamWatchdog(for: generation)
        for await event in turn.events {
            guard turnGeneration == generation else { break }
            rebuildReplyIfFirst(event)
            apply(event)
            stopRunOnceNamed()
            steerOnceNamed()
            guard turnGeneration == generation else { break }
            streamFrameCount += 1
            if case .statusTimestamp(let stamped) = event { streamStatusAt = stamped }
            if let phase = Self.backgroundPhase(for: event) { backgroundUseCase.update(phase) }
            for agentEvent in agentEvents(for: event) { continuation.yield(agentEvent) }
        }
        turnDidEnd(for: generation)
    }

    /// What one event of the turn's stream says to the chat, as the events a turn streams.
    private func agentEvents(for event: AgentTurnEvent) -> [AgentEvent] {
        switch event {
        case .taskStarted:
            return []
        case .stateChanged:
            return []
        case .statusTimestamp:
            return []
        case .textAppended(_, let text):
            return [.token(text)]
        case .textReplaced(_, let text):
            // A whole text replaces what the row held: the row is cleared before it is written.
            return [.responseDiscarded, .token(text)]
        case .thoughtAppended(_, let text):
            return [.reasoning(text)]
        case .thoughtReplaced(_, let text):
            return [.responseDiscarded, .reasoning(text)]
        case .toolCall(let activity):
            return [.toolCallStarted(ToolCall(
                id: activity.pairingKey, type: "function",
                function: ToolCallFunction(name: activity.name, arguments: activity.arguments)
            ))]
        case .toolResult(let activity):
            return [.toolCallCompleted(
                toolCallId: activity.pairingKey, result: activity.response ?? "", searchResults: nil
            )]
        case .a2ui:
            return []
        case .questionAsked:
            // The turn parks on the question; `apply` placed it, and the chat reads it from there.
            return []
        case .usageReported(let usage):
            return [.usage(usage)]
        case .finished(let state):
            turnOutcome = state
            return []
        case .failed(let error):
            turnFailure = error
            return []
        }
    }

    /// A part of an artifact: a file becomes an image row when it holds bytes, and its data goes
    /// to the surfaces or to a tool row by what it carries.
    private func partEvents(id: String, part: A2APart) -> [AgentEvent] {
        switch part {
        case .text:
            // The artifact's text already went by the text events; nothing more to say.
            return []
        case .file(let file):
            guard case .bytes(let data) = file.content else { return [] }
            return [.image(data)]
        case .data(let dataPart):
            applyDataPart(id: id, dataPart: dataPart)
            return []
        }
    }

    /// A message of the task: a direct reply or a note attached to its state, told once.
    private func messageEvents(_ message: A2AMessage) -> [AgentEvent] {
        guard message.role == .agent else { return [] }
        let text = message.text
        guard !text.isEmpty else { return [] }
        let id = message.messageID.isEmpty ? UUID().uuidString : message.messageID
        setAgentText(id: scopedBlockID(id), text: text)
        return [.responseDiscarded, .token(text)]
    }

    /// The block id an artifact or message id is shown under: scoped to the task through
    /// `AgentTranscriptID`, so two tasks of one context that reuse an artifact id do not collide.
    /// The stream bridge scopes what it maps already, and an id that names the task stays as it
    /// is; an event that names none keeps the bare id.
    func scopedBlockID(_ id: String) -> String {
        AgentTranscriptID.scoped(id, to: taskID)
    }

}

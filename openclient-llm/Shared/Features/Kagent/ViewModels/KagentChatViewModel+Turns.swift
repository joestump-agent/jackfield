//
//  KagentChatViewModel+Turns.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// A turn's life inside the chat: how it begins, how its events are followed until its stream
// ends or the chat moves on from it, and how the chat is emptied for another session or
// transcript.
// MARK: - Turns and lifecycle

extension KagentChatViewModel {
    /// Starts tracking a new turn, already running as `taskID` when it is one attached to again.
    /// - returns: The turn's generation, which its tasks check before they act.
    func beginTurn(taskID: String? = nil) -> Int {
        phase = .sending
        turnBeganAt = Date()
        self.taskID = taskID
        turnMessageID = nil
        turnOutcome = nil
        turnFailure = nil
        turnUsage = nil
        isCancelRequested = false
        turnGeneration += 1
        backgroundUseCase.begin { [weak self] in
            self?.backgroundTimeExpired()
        }
        return turnGeneration
    }

    /// Shows a turn's events as they arrive, until its stream ends or the chat moves on from it.
    /// The view model stays alive for as long as the turn streams; Stop, leaving the turn, and a
    /// turn that ends release it.
    func follow(_ turn: KagentTurnStream, for generation: Int) async {
        guard turnGeneration == generation, !Task.isCancelled else {
            turn.cancel()
            turnDidEnd(for: generation)
            return
        }
        activeTurn = turn
        phase = .streaming
        streamDidBegin?(self)
        startStreamWatchdog(for: generation)
        for await event in turn.events {
            guard turnGeneration == generation else { break }
            rebuildReplyIfFirst(event)
            apply(event)
            streamFrameCount += 1
            if case .statusTimestamp(let stamped) = event { streamStatusAt = stamped }
            if let phase = Self.backgroundPhase(for: event) { backgroundUseCase.update(phase) }
        }
        turnDidEnd(for: generation)
    }

    /// Closes the stream of the turn in progress without stopping its run on the server.
    func closeTurnStream() {
        if isTurnActive {
            activeTurn?.cancel()
            turnTask?.cancel()
            clearTurn(succeeded: false)
        }
        // Whatever the turn's tasks do from here on belongs to no transcript.
        turnGeneration += 1
        isCancelRequested = false
        lostTurn = nil
    }
}

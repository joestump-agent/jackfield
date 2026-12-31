//
//  A2ATurnEngine+Turns.swift
//  openclient-llm
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Turns and lifecycle

/// A chat's turns and the lifecycle around them: a turn begins and is followed as its frames
/// arrive, the chat keys itself by the context its frames name, and opening another chat or
/// starting a new one leaves the previous target as it is.
extension A2ATurnEngine {
    /// Starts tracking a new turn, already running as `taskID` when it is one attached to again.
    /// - returns: The turn's generation, which its tasks check before they act.
    func beginTurn(taskID: String? = nil) -> Int {
        phase = .sending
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
    func follow(_ turn: AgentTurnStream, for generation: Int) async {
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
            if agentContextID == nil { agentContextID = session?.id }
            if agentContextID == nil, case .taskStarted(_, let contextID) = event, !contextID.isEmpty {
                adoptServerContext(contextID)
            }
            rebuildReplyIfFirst(event)
            apply(event)
            stopRunOnceNamed()
            steerOnceNamed()
            guard turnGeneration == generation else { break }
            streamFrameCount += 1
            if case .statusTimestamp(let stamped) = event { streamStatusAt = stamped }
            if let phase = Self.backgroundPhase(for: event) { backgroundUseCase.update(phase) }
        }
        turnDidEnd(for: generation)
    }

    /// Leaves a turn for another transcript. Its stream closes here and the agent's run goes on
    /// on the server, where reopening the session finds it.
    /// - parameter contextID: The context the chat goes to. A stopped run holds up only the
    ///   next message of its own context, so the stop is forgotten for any other.
    private func abandonTurn(to contextID: String?) {
        closeTurnStream()
        needsResume = false
        if contextID != agentContextID { stopTask = nil }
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

    /// Lets go of a chat that is off screen and idle: its pending writes and lookups end with
    /// it, and the next opening makes a fresh chat that catches up from the server.
    func release() {
        mirrorTask?.cancel()
        resolveSessionTask?.cancel()
        transcriptTask?.cancel()
        historyTask?.cancel()
        streamWatchdogTask?.cancel()
        backgroundUseCase.end(success: false)
    }

    func open(_ summary: A2AContextSummary, keepingConversation: Bool = false) {
        abandonTurn(to: summary.id)
        resetQuestion()
        // A mirror write of the previous target, still in flight, must not bind the chat this
        // one opens to the context the previous one ran in.
        mirrorTask?.cancel()
        if !keepingConversation {
            // Another session is another conversation. The next write adopts the one bound to
            // this session or makes it a new one, instead of writing this session's turns over the
            // old session's transcript.
            conversationID = UUID()
            mirroredConversation = nil
        }
        awaitsBoundSession = false
        session = summary
        agentContextID = summary.id
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        // The rows the device saved stay on screen while the server is asked for its own.
        if keepingConversation { seedBlocksFromMirror() }
        loadTranscript()
        onTargetChanged?()
    }

    func startNewChat() {
        abandonTurn(to: nil)
        resetQuestion()
        // A mirror write of the previous chat, still in flight, must not bind the blank chat to
        // the context the previous one ran in.
        mirrorTask?.cancel()
        session = nil
        agentContextID = nil
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        // A new chat is a new conversation: keeping the old one's id would write the new session's
        // turns over the old session's transcript and rebind its conversation.
        conversationID = UUID()
        mirroredConversation = nil
        awaitsBoundSession = false
        conversationStarters = getConversationStartersUseCase.execute(count: 4, context: .agent(id: agent.id))
        onTargetChanged?()
    }

    /// Signs the user out of this chat: the session and its transcript belong to a principal.
    func sessionInvalidated() {
        abandonTurn(to: nil)
        discardTranscript()
    }

    func discardTranscript() {
        dropTextBatch()
        resetQuestion()
        session = nil
        agentContextID = nil
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        historySessions = []
        historyState = .idle
        // The conversation stays the chat's, so a later sign-in finds its session again. Nothing
        // is sent until that happens.
        awaitsBoundSession = mirroredConversation != nil
    }

}

//
//  A2ATurnEngine+Lifecycle.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Connect
import Foundation

extension A2ATurnEngine {
    // MARK: - Turn lifecycle

    /// Shows a turn's events as they arrive, until its stream ends or the chat moves on from it.
    /// The engine stays alive for as long as the turn streams; Stop, leaving the turn, and a turn
    /// that ends release it.
    func follow(
        _ turn: KagentTurnStream, for generation: Int,
        into continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async {
        guard turnGeneration == generation, !Task.isCancelled else {
            turn.cancel()
            turnDidEnd(for: generation)
            return
        }
        activeTurn = turn
        phase = .streaming
        onTurnBeganStreaming?()
        startStreamWatchdog(for: generation)
        for await event in turn.events {
            guard turnGeneration == generation else { break }
            rebuildReplyIfFirst(event)
            apply(event)
            streamFrameCount += 1
            if case .statusTimestamp(let stamped) = event { streamStatusAt = stamped }
            if let phase = Self.backgroundPhase(for: event) { backgroundUseCase.update(phase) }
            for agentEvent in agentEvents(for: event) { continuation.yield(agentEvent) }
        }
        turnDidEnd(for: generation)
    }

    /// What one event of the turn's stream says to the chat, as the events a turn streams.
    private func agentEvents(for event: KagentTurnEvent) -> [AgentEvent] {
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

    /// The block id an artifact or message id is shown under: scoped to the task, so two tasks of
    /// one context that reuse an artifact id do not collide.
    func scopedBlockID(_ id: String) -> String {
        guard let taskID, !taskID.isEmpty else { return id }
        return "\(taskID):\(id)"
    }

    /// Ends the turn a task ran, unless the transcript has moved on from it. A turn the user
    /// stopped ends as stopped, whatever its cancelled call threw.
    func turnDidEnd(for generation: Int, failingWith error: (any Error)? = nil) {
        guard turnGeneration == generation else { return }
        turnDidEnd(failingWith: isCancelRequested || error is CancellationError ? nil : error)
    }

    private func turnDidEnd(failingWith error: (any Error)? = nil) {
        if let error { turnFailure = error as? KagentError ?? .unknown(code: .unknown) }
        let outcome = turnOutcome
        let wasCancelled = isCancelRequested
        let runningTaskID = taskID
        let lostMessageID = runningTaskID == nil ? turnMessageID : nil
        // The stream of a turn the user stopped can close as cancelled, which is the stop itself.
        // A send the server refused to take is tried again under the same id while the bound
        // lasts, and handed back to the composer when it does not. Neither is the plain end of a
        // turn below: a message that may still land, or never landed at all, is not left shown
        // as sent.
        guard case .ends(let failure) = settleSendRefusal(
            wasCancelled ? nil : turnFailure, wasCancelled: wasCancelled
        ) else { return }
        // A stop reaches the server, and a stopped run asks nothing any more.
        if wasCancelled { resetQuestion() }
        clearTurn(succeeded: failure == nil && (outcome == nil || outcome == .completed))
        // Only a turn parked on a question it can still be given leaves a call running.
        if failure != nil || outcome != .inputRequired || pendingQuestion == nil { endOpenToolRows() }
        // The server never said how a run it had started ended: it may still be going. A turn whose
        // task was never named is caught up by the message it sent, which the server may have taken
        // even though no frame ever said so.
        let mayStillRun = !wasCancelled && session != nil
            && (outcome == nil || outcome == .interrupted) && failure.map(Self.invalidatesSession) != true
            && (runningTaskID != nil || lostMessageID != nil)
        if mayStillRun, turnLostItsStream(failingWith: failure, through: lostMessageID) { return }
        reportTurnEnd(outcome: outcome, failure: failure, wasCancelled: wasCancelled)
        if let runningTaskID { settledTaskID = runningTaskID }
        // A failure that invalidates the session emptied the transcript above, so the blocks left
        // are its notice alone: writing them would replace the local conversation's transcript
        // with nothing, and sync that to the device's other copies.
        let keepsTranscript = failure.map(Self.invalidatesSession) != true
        if keepsTranscript, !blocks.isEmpty { scheduleMirrorPersistence() }
    }

    /// Tells the chat how a settled turn ended: its failure, the question it parks on, or the
    /// state its run ended in.
    private func reportTurnEnd(
        outcome: KagentTurnState?, failure: KagentError?, wasCancelled: Bool
    ) {
        if let failure {
            if Self.invalidatesSession(failure) {
                discardTranscript()
            }
            appendFailure(failure.localizedDescription)
        } else if outcome == .inputRequired, pendingQuestion != nil {
            // The turn is parked on a question the chat can answer: it is asked, not reported.
            isQuestionPresented = true
        } else if let outcome, outcome != .completed, !(wasCancelled && outcome == .inputRequired) {
            appendTurnEnded(outcome)
        } else if wasCancelled {
            appendTurnEnded(.cancelled)
        }
    }

    /// Leaves a turn for another transcript. Its stream closes here and the agent's run goes on
    /// on the server, where reopening the session finds it.
    private func abandonTurn() {
        closeTurnStream()
        needsResume = false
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

    func open(_ summary: KagentSessionSummary, keepingConversation: Bool = false) {
        abandonTurn()
        resetQuestion()
        if !keepingConversation {
            // Another session is another conversation. The next write adopts the one bound to
            // this session or makes it a new one, instead of writing this session's turns over the
            // old session's transcript.
            conversationID = UUID()
            mirroredConversation = nil
        }
        awaitsBoundSession = false
        session = summary
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        loadTranscript()
        onTargetChanged?()
    }

    func startNewChat() {
        abandonTurn()
        resetQuestion()
        session = nil
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        // A new chat is a new conversation: keeping the old one's id would write the new session's
        // turns over the old session's transcript and rebind its conversation.
        conversationID = UUID()
        mirroredConversation = nil
        awaitsBoundSession = false
        onTargetChanged?()
    }

    /// Signs the user out of this chat: the session and its transcript belong to a principal.
    func sessionInvalidated() {
        abandonTurn()
        discardTranscript()
    }

    func discardTranscript() {
        resetQuestion()
        session = nil
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        historySessions = []
        historyState = .idle
        // The conversation stays the chat's, so a later sign-in finds its session again. Nothing
        // is sent until that happens.
        awaitsBoundSession = mirroredConversation != nil
    }

    /// Connects the chat to its local conversation and the conversation to its session: a chat
    /// opened with a session adopts the conversation bound to that session, and a chat opened
    /// from recents adopts the session its conversation is bound to. Runs when the chat appears,
    /// and again when the user comes back while a bound session could not be read. A binding the
    /// server or the device does not hold simply leaves the chat as it was.
    func resolveBindingSession() {
        resolveSessionTask?.cancel()
        let conversationRepository = conversationRepository
        let knownSessionID = session?.id
        let knownConversationID = session == nil ? conversationID : nil
        if session == nil, mirroredConversation != nil { awaitsBoundSession = true }
        isResolvingBoundSession = true
        resolveSessionTask = Task { [weak self] in
            guard let self else { return }
            defer {
                // A lookup another one replaced leaves the flag to the one that replaced it.
                if !Task.isCancelled { self.isResolvingBoundSession = false }
            }
            do {
                let bindings = try await conversationRepository.loadAgentBindings()
                guard !Task.isCancelled else { return }
                if let knownSessionID, self.mirroredConversation == nil,
                   let binding = bindings.first(where: { $0.sessionID == knownSessionID }) {
                    let conversations = try await conversationRepository.loadLocal()
                    guard !Task.isCancelled, self.mirroredConversation == nil,
                          let conversation = conversations.first(where: { $0.id == binding.conversationId }) else {
                        return
                    }
                    self.mirroredConversation = conversation
                    self.conversationID = conversation.id
                    self.onTargetChanged?()
                    return
                }
                guard knownSessionID == nil else { return }
                guard let sessionID = bindings.first { $0.conversationId == knownConversationID }?.sessionID,
                      !sessionID.isEmpty else {
                    // Nothing binds this conversation to a session: a send starts one, under this
                    // conversation.
                    self.awaitsBoundSession = false
                    return
                }
                do {
                    let repository = try await self.activeRepository()
                    let summary = try await repository.getSession(id: sessionID)
                    guard !Task.isCancelled, self.session == nil else { return }
                    self.open(summary, keepingConversation: true)
                } catch let error as KagentError {
                    switch error {
                    case .notFound, .permissionDenied, .failedPrecondition:
                        // The server no longer holds the session, or will not let this user read
                        // it, so there is nothing to send into: a send starts one, under this
                        // conversation.
                        self.awaitsBoundSession = false
                    default:
                        throw error
                    }
                }
            } catch {
                // A chat with no binding to resolve is the normal state of a new chat. One whose
                // bound session cannot be read stays unable to send, and asks again when the user
                // comes back.
            }
        }
    }

}

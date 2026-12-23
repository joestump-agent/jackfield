//
//  KagentChatViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentChatViewModel

/// The chat with one agent. The session is created on the first message, each turn is
/// one A2A stream, and the transcript lives in memory until the view model goes away. Only Stop
/// ends an agent's run: leaving the chat closes the stream, and the chat attaches to the run
/// again when it is back in front. Every finished turn and every transcript reload is also
/// written into the chat's local `Conversation`, which feeds recents, search, and offline
/// reading; the agent server stays the source of truth.
///
/// `KagentChatViewModel` is `A2ATurnEngine`. The stored properties, the nested `Phase` and
/// `TranscriptState`, both initializers, `deinit`, `resetSurfaces`, and the derived turn state
/// live on the engine; this extension carries the turn lifecycle.
extension A2ATurnEngine {
    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .draftChanged(let text):
            draft = text
        case .sendTapped:
            sendDraft()
        case .stopTapped:
            stopTurn()
        case .viewAppeared:
            showsTokenUsage = settingsManager.getShowTokenUsage()
            showsDebugDetails = settingsManager.getShowAgentDebugDetails()
            resolveBindingSession()
            loadTranscriptIfNeverAsked()
            seedBlocksFromMirror()
            userCameBack()
        case .transcriptRetryTapped:
            retryTranscript()
        case .historyOpened, .historyRefreshTapped:
            loadHistory()
        case .sessionSelected(let summary):
            open(summary)
        case .newChatTapped:
            startNewChat()
        case .signedOut:
            sessionInvalidated()
        case .sceneBecameActive, .sceneEnteredBackground, .connectionMayHaveDropped:
            sceneChanged(event)
        }
    }

    // MARK: - Private

    func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        // A send the server never takes returns to the composer exactly as the user typed it.
        let typed = draft
        draft = ""
        automaticResumeCount = 0
        // The chat names the message it sends: that id is what a turn whose stream closed before the
        // server named its task is still found by in the session's transcript.
        let messageID = UUID().uuidString
        let activeA2ARepository = a2aRepository
        beginTurn(showing: text, messageID: messageID) { repository, sessionID, agentID in
            if let a2aRepository = activeA2ARepository {
                let message = A2AMessage(messageID: messageID, contextID: sessionID, text: text)
                return try await A2ATask.kagentTurnStream(from: a2aRepository.startTurn(A2ASendRequest(message)))
            }
            return try await repository.streamTurn(
                sessionID: sessionID, agentID: agentID, text: text, messageID: messageID
            )
        }
        sendRetry = PendingSend(draft: typed, text: text, messageID: messageID)
    }

    /// Starts a turn: shows what the user sent, creates the session when there is none, and
    /// applies the events of the stream `open` returns until it ends.
    /// - parameter messageID: The A2A id to send the message under, which the chat keeps so that it
    ///   can look its own message up in a transcript. Without one the row takes an id of its own, as
    ///   answering a question does: the repository names that message, so it has nothing to look for.
    /// - parameter open: Sends the turn. It receives the repository, the session id, and the agent id.
    func beginTurn(
        showing text: String,
        messageID: String? = nil,
        open: @escaping @Sendable (any KagentRepository, String, String) async throws -> KagentTurnStream
    ) {
        phase = .sending
        taskID = nil
        turnMessageID = messageID
        lostTurn = nil
        turnOutcome = nil
        turnFailure = nil
        turnUsage = nil
        isCancelRequested = false
        blocks.append(.userMessage(id: messageID ?? UUID().uuidString, text: text, sentAt: Date()))
        let existingSessionID = session?.id
        let name = Self.sessionName(for: text)
        turnGeneration += 1
        let generation = turnGeneration
        backgroundUseCase.begin { [weak self] in
            self?.backgroundTimeExpired()
        }
        turnTask = Task { [weak self] in
            do {
                guard let self else { return }
                let repository = try await self.activeRepository()
                let agentID = self.agentID
                let target: String
                if let existingSessionID {
                    target = existingSessionID
                } else if self.a2aRepository != nil {
                    target = self.contextID ?? ""
                    if self.transcript == .notLoaded { self.transcript = .loaded }
                } else {
                    let created = try await repository.createSession(agentID: agentID, name: name)
                    guard self.adopt(created, for: generation) else { return }
                    target = created.id
                    // A stop that lost the race with the answer must not send the message.
                    try Task.checkCancellation()
                }
                let turn = try await open(repository, target, agentID)
                await self.follow(turn, for: generation)
            } catch {
                self?.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// Takes the session a turn created, unless the turn was left while it was being created.
    func adopt(_ created: KagentSessionSummary, for generation: Int) -> Bool {
        guard turnGeneration == generation else { return false }
        session = created
        if a2aRepository == nil { contextID = created.id }
        // It was created here, empty: there is no stored transcript to load over the turn.
        transcript = .loaded
        awaitsBoundSession = false
        // The conversation and its binding are written as soon as the session exists, not only
        // when the turn ends: a reconcile that runs during the first turn would otherwise give the
        // session a second conversation, and recents shows the chat from its first message.
        if !blocks.isEmpty { scheduleMirrorPersistence() }
        onTargetChanged?()
        return true
    }

    func stopTurn() {
        guard isTurnActive else {
            // Nothing streams, but a turn that waits for an answer is still the server's to stop.
            stopWaitingForAnswer()
            return
        }
        phase = .cancelling
        isCancelRequested = true
        // Close the stream now so the user is never left waiting on a run that keeps going.
        activeTurn?.cancel()
        let endingTurn = turnTask
        turnTask?.cancel()
        turnTask = nil
        guard let taskID, let sessionID = session?.id else { return }
        let agentID = agentID
        let generation = turnGeneration
        Task { [weak self] in
            do {
                // The cancelled turn cleans itself up when it resumes, and on a busy main actor
                // that resumption can land after a fast cancel answer. Waiting for it keeps the
                // turn's Stopped notice in place before a completed run's transcript loads over it.
                await endingTurn?.value
                guard let self else { return }
                let repository = try await self.activeRepository()
                let state: KagentTurnState
                if let a2aRepository = self.a2aRepository {
                    state = A2ATask.kagentState(from: try await a2aRepository.cancelTask(id: taskID).status.state)
                } else {
                    state = try await repository.cancelTurn(sessionID: sessionID, agentID: agentID, taskID: taskID)
                }
                // The run finished before the stop reached it: the server holds the whole reply,
                // and what the closed stream left here is only its beginning.
                guard state == .completed, self.turnGeneration == generation else { return }
                self.loadTranscript()
            } catch KagentError.notFound, KagentError.failedPrecondition {
                // The run had already ended: there is nothing left to stop.
            } catch {
                guard let self, self.turnGeneration == generation else { return }
                self.appendFailure(String(localized: "The agent may still be running on the server."))
            }
        }
    }

    /// Ends the turn a task ran, unless the transcript has moved on from it. A turn the user
    /// stopped ends as stopped, whatever its cancelled call threw.
    func turnDidEnd(for generation: Int, failingWith error: (any Error)? = nil) {
        guard turnGeneration == generation else { return }
        turnDidEnd(failingWith: isCancelRequested || error is CancellationError ? nil : error)
    }

    func turnDidEnd(failingWith error: (any Error)? = nil) {
        if let error {
            turnFailure = (error as? KagentError) ?? (error as? A2AError).map { KagentError($0) } ?? .unknown
        }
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
            wasCancelled && turnFailure == .cancelled ? nil : turnFailure, wasCancelled: wasCancelled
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
        if let runningTaskID { settledTaskID = runningTaskID }
        // A failure that invalidates the session emptied the transcript above, so the blocks left
        // are its notice alone: writing them would replace the local conversation's transcript
        // with nothing, and sync that to the device's other copies.
        let keepsTranscript = failure.map(Self.invalidatesSession) != true
        if keepsTranscript, !blocks.isEmpty {
            if a2aRepository != nil, contextID == nil, let runningTaskID {
                scheduleA2ATaskMirrorPersistence(taskID: runningTaskID)
            } else {
                scheduleMirrorPersistence()
            }
        }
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
        onTurnBeganStreaming?()
        startStreamWatchdog(for: generation)
        for await event in turn.events {
            guard turnGeneration == generation else { break }
            if contextID == nil { contextID = session?.id }
            rebuildReplyIfFirst(event)
            apply(event)
            streamFrameCount += 1
            if case .statusTimestamp(let stamped) = event { streamStatusAt = stamped }
            if let phase = Self.backgroundPhase(for: event) { backgroundUseCase.update(phase) }
        }
        turnDidEnd(for: generation)
    }

    /// Leaves a turn for another transcript. Its stream closes here and the agent's run goes on
    /// on the server, where reopening the session finds it.
    func abandonTurn() {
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
        contextID = summary.id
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
        contextID = nil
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
        contextID = nil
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
//
//  A2ATurnEngine+TurnLifecycle.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2ATurnEngine

/// The chat with one agent. The server names the session inside the first message's turn,
/// each turn is one A2A stream, and the transcript lives in memory until the view model goes away. Only Stop
/// ends an agent's run: leaving the chat closes the stream, and the chat attaches to the run
/// again when it is back in front. Every finished turn and every transcript reload is also
/// written into the chat's local `Conversation`, which feeds recents, search, and offline
/// reading; the agent server stays the source of truth.
///
/// The stored properties, the nested `Phase` and `TranscriptState`, the initializer, `deinit`,
/// `resetSurfaces`, and the derived turn state live on the engine; this extension carries the turn
/// lifecycle.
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
            handleViewAppeared()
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
        case .regenerateCustomizationTapped:
            regenerateCustomization()
        case .sceneBecameActive, .sceneEnteredBackground, .connectionMayHaveDropped:
            sceneChanged(event)
        }
    }

    // MARK: - Private

    private func handleViewAppeared() {
        showsTokenUsage = settingsManager.getShowTokenUsage()
        showsDebugDetails = settingsManager.getShowAgentDebugDetails()
        resolveBindingSession()
        loadTranscriptIfNeverAsked()
        seedBlocksFromMirror()
        userCameBack()
        if isEmpty && conversationStarters.isEmpty {
            conversationStarters = getConversationStartersUseCase.execute(
                count: 4,
                context: .agent(id: agent.id)
            )
        }
    }

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        // A send the server never takes returns to the composer exactly as the user typed it.
        let typed = draft
        draft = ""
        automaticResumeCount = 0
        // The chat names the message it sends: that id is what a turn whose stream closed before the
        // server named its task is still found by in the session's transcript.
        let messageID = UUID().uuidString
        let a2aRepository = a2aRepository
        beginTurn(showing: text, messageID: messageID) { contextID in
            let message = A2AMessage(messageID: messageID, contextID: contextID, text: text)
            return try await A2ATask.agentTurnStream(from: a2aRepository.startTurn(A2ASendRequest(message)))
        }
        sendRetry = PendingSend(draft: typed, text: text, messageID: messageID)
    }

    /// Starts a turn: shows what the user sent, and applies the events of the stream `open`
    /// returns until it ends.
    /// - parameter messageID: The A2A id to send the message under, which the chat keeps so that it
    ///   can look its own message up in a transcript. Without one the row takes an id of its own, as
    ///   answering a question does: the engine names that message, so it has nothing to look for.
    /// - parameter open: Sends the turn. It receives the context id the message is sent under.
    func beginTurn(
        showing text: String,
        messageID: String? = nil,
        open: @escaping @Sendable (String) async throws -> AgentTurnStream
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
        turnGeneration += 1
        let generation = turnGeneration
        backgroundUseCase.begin { [weak self] in
            self?.backgroundTimeExpired()
        }
        turnTask = Task { [weak self] in
            do {
                guard let self else { return }
                // The server names the context of a first message: a chat with no context yet
                // sends an empty one and takes the context its first frame carries.
                let target = self.session?.id ?? self.agentContextID ?? ""
                if self.session == nil, self.agentContextID == nil, self.transcript == .notLoaded {
                    self.transcript = .loaded
                }
                let turn = try await open(target)
                await self.follow(turn, for: generation)
            } catch {
                self?.turnDidEnd(for: generation, failingWith: error)
            }
        }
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
        guard let taskID else { return }
        let generation = turnGeneration
        Task { [weak self] in
            do {
                // The cancelled turn cleans itself up when it resumes, and on a busy main actor
                // that resumption can land after a fast cancel answer. Waiting for it keeps the
                // turn's Stopped notice in place before a completed run's transcript loads over it.
                await endingTurn?.value
                guard let self else { return }
                let state = A2ATask.agentTurnState(
                    from: try await self.a2aRepository.cancelTask(id: taskID).status.state
                )
                // The run finished before the stop reached it: the server holds the whole reply,
                // and what the closed stream left here is only its beginning.
                guard state == .completed, self.turnGeneration == generation else { return }
                self.loadTranscript()
            } catch A2AError.taskNotFound, A2AError.taskNotCancelable {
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
            turnFailure = (error as? AgentChatError) ?? (error as? A2AError).map { AgentChatError($0) } ?? .unknown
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
            if agentContextID == nil, let runningTaskID {
                scheduleA2ATaskMirrorPersistence(taskID: runningTaskID)
            } else {
                scheduleMirrorPersistence()
            }
        }
    }
}

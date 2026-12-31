//
//  A2ATurnEngine+Resume.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// How a chat keeps up with an agent's run it is not streaming: the run goes on on the server
/// when the stream closes, and the chat reloads the session and attaches to it again.
extension A2ATurnEngine {
    // MARK: - Stored transcripts

    /// A stored session's transcript loads once, the first time its chat appears.
    func loadTranscriptIfNeverAsked() {
        if session != nil, transcript == .notLoaded { loadTranscript() }
    }

    /// Whether a failed load can be tried again now. The transcript would replace the rows of a
    /// turn in progress when it lands, so Retry is disabled until the turn is over.
    var canRetryTranscript: Bool {
        if case .failed = transcript { return !isTurnActive }
        return false
    }

    func retryTranscript() {
        if canRetryTranscript { loadTranscript() }
    }

    /// Replaces the transcript with the server's, and attaches to the session's last turn when its
    /// run is still going. Rows the chat already shows stay until then, as a refresh.
    /// - parameter resuming: Whether the chat is catching up with a turn whose stream closed. Its
    ///   rows stay on screen when the load fails, and the chat tries again when it is next in front.
    func loadTranscript(resuming: Bool = false) {
        guard let contextID = session?.id ?? self.agentContextID else { return }
        transcriptTask?.cancel()
        // A chat catching up with a lost turn takes no message, which would forget that turn.
        transcript = blocks.isEmpty || resuming ? .loading : .refreshing
        transcriptTask = Task { [weak self] in
            do {
                guard let self else { return }
                let loaded = try await self.loadA2ATranscript(contextID: contextID)
                guard (self.session?.id ?? self.agentContextID) == contextID, !Task.isCancelled else {
                    return
                }
                self.noteActivity(at: loaded.lastActivityAt)
                // A turn that never named its task is only the server's when its transcript holds
                // the message the chat sent for it. Without that message the server has nothing of
                // the turn, and the rows the chat holds are what the user has to go on.
                if let lostTurn = self.lostTurn {
                    self.lostTurn = nil
                    guard loaded.holds(messageID: lostTurn.messageID) else {
                        self.transcript = .loaded
                        self.appendLostTurn(lostTurn)
                        return
                    }
                }
                // A session that waits for an answer, or still runs, is not free for the message
                // held for this refresh, and only the server's copy could say so.
                if loaded.endsWithOpenTurn { self.takeBackHeldSend() }
                self.load(loaded.entries, keeping: self.takeRowsSentDuringRefresh())
                self.transcript = .loaded
                if case .turnRunning(let taskID)? = loaded.entries.last { self.reattach(to: taskID) }
            } catch {
                // A load another one replaced was cancelled, which is not a failure to show.
                guard let self, (self.session?.id ?? self.agentContextID) == contextID, !Task.isCancelled else {
                    return
                }
                let failure = AgentChatError(reading: error) ?? .invalidResponse
                self.refreshSentRowID = nil
                if Self.invalidatesSession(failure) {
                    self.takeBackHeldSend()
                    self.discardTranscript()
                    self.appendFailure(failure.localizedDescription)
                } else if resuming {
                    self.transcript = .loaded
                    self.needsResume = true
                    self.appendFailure(failure.localizedDescription)
                } else {
                    self.transcript = .failed(failure.localizedDescription)
                    // The rows the local mirror holds are what the user has to go on until the
                    // server answers.
                    self.seedBlocksFromMirror()
                }
            }
        }
    }

    // MARK: - Sending during a refresh

    /// Holds a message until the refresh under way has ended, so that the server's transcript
    /// cannot replace the turn the message starts. A refresh that failed holds nothing back.
    func waitForRefresh() async {
        var awaited: Task<Void, Never>?
        while transcript == .refreshing, let refresh = transcriptTask, refresh != awaited, !Task.isCancelled {
            awaited = refresh
            await Self.awaitUnlessCancelled(refresh)
        }
    }

    /// Hands a message held for the refresh back to the composer, because it cannot be sent. The
    /// server never had it, so nothing else would hold it.
    /// - returns: Whether a message was held.
    @discardableResult
    func takeBackHeldSend() -> Bool {
        guard transcript == .refreshing, isSendHeld, !isCancelRequested, let send = sendRetry else { return false }
        closeTurnStream()
        returnToComposer(send)
        return true
    }

    /// The rows from the first message sent during the refresh on, which the server does not have.
    private func takeRowsSentDuringRefresh() -> [AgentChatBlock] {
        defer { refreshSentRowID = nil }
        guard let refreshSentRowID, let start = blocks.firstIndex(where: { $0.id == refreshSentRowID }) else {
            return []
        }
        return Array(blocks[start...])
    }

    // MARK: - Catching up

    /// The app came to the foreground, where a turn that lost its stream catches up, left it, or
    /// had its connection change under it by a wake or a path handoff that never moved. Leaving
    /// the foreground also stops a streaming turn's silence watch: what an app away from the front
    /// missed is what its return reads, not what the watch would ask.
    func sceneChanged(_ event: Event) {
        guard case .sceneBecameActive = event else {
            // Only the scene leaving says the app went away; a connectivity event asks for the
            // catch-up the return from the background runs.
            if case .connectionMayHaveDropped = event {
                connectionMayHaveDropped()
            } else {
                isInForeground = false
                stopStreamWatchdog()
            }
            return
        }
        let wasInBackground = !isInForeground
        isInForeground = true
        if wasInBackground { reattachAfterBackground() }
        userCameBack()
        restartStreamWatchdogIfNeeded()
    }

    /// The Mac woke from sleep, or a satisfied path moved to other interfaces. Either can leave
    /// an open stream waiting on a connection the system threw away, and neither moves the scene
    /// to say so. A chat in front catches up exactly the way it does on return from the
    /// background: an active turn re-attaches rather than trusting the stream it kept, and an
    /// idle chat checks its session for changes. A chat the scene left behind asks nothing,
    /// because its next scene in front runs the same catch-up anyway.
    func connectionMayHaveDropped() {
        guard isInForeground else { return }
        reattachAfterBackground()
        userCameBack()
    }

    /// The app is back from the background, where an open stream may have died without an error.
    /// A turn whose run the server named attaches to it again rather than trusting the connection
    /// it kept; the subscription's first frame, a snapshot of the task, rebuilds its reply. A turn
    /// being stopped, and one waiting for an answer, have nothing to re-attach.
    func reattachAfterBackground() {
        guard isTurnActive, phase != .cancelling, let runningTaskID = taskID else { return }
        closeTurnStream()
        reattach(to: runningTaskID)
    }

    /// The user is back, in front of the chat or of the app. A turn that lost its stream in the
    /// meantime catches up now, a session that changed while the chat was away is read again, and
    /// the session a recents row's conversation is bound to is looked for again when the server
    /// could not answer before.
    func userCameBack() {
        automaticResumeCount = 0
        resumeIfNeeded()
        checkSessionActivity()
        if awaitsBoundSession, !isResolvingBoundSession { resolveBindingSession() }
    }

    /// The chat asks the server, with one cheap request, whether any task of the session changed
    /// since the newest task status the chat has seen, and reads the transcript again when it did.
    /// A turn streaming here keeps its own frames coming and is left alone, and a check that fails
    /// says nothing: the next time the chat is in front tries again.
    func checkSessionActivity() {
        guard !isCheckingActivity, !isTurnActive, transcript == .loaded,
              let contextID = session?.id ?? self.agentContextID else { return }
        isCheckingActivity = true
        let after = latestActivityAt ?? .distantPast
        let generation = turnGeneration
        Task { [weak self] in
            let newest: Date?
            do {
                guard let self else { return }
                var query = A2ATaskQuery()
                query.contextID = contextID
                query.statusTimestampAfter = after
                query.includeArtifacts = false
                newest = try await self.a2aRepository.listTasks(query).compactMap { $0.status.timestamp }.max()
            } catch {
                self?.isCheckingActivity = false
                return
            }
            guard let self, (self.session?.id ?? self.agentContextID) == contextID,
                  self.turnGeneration == generation, !Task.isCancelled else {
                self?.isCheckingActivity = false
                return
            }
            self.noteActivity(at: newest)
            self.isCheckingActivity = false
            guard !self.isTurnActive else { return }
            if newest != nil { self.loadTranscript() }
        }
    }

    /// Keeps the newest task status timestamp the chat has seen, so that a later check of the
    /// session asks only for what is newer.
    func noteActivity(at date: Date?) {
        guard let date else { return }
        if let latest = latestActivityAt {
            latestActivityAt = max(latest, date)
        } else {
            latestActivityAt = date
        }
    }

    /// A turn's stream closed while its run may still be going: the server had not said how it
    /// ended. The chat reloads the session now when it is in front, or when it next is.
    /// - parameter failure: What the turn's stream ended with, which the chat reports when the
    ///   session's transcript turns out not to hold the message it was looking for.
    /// - parameter messageID: The message of a turn no frame ever named a task for. `nil` is a turn
    ///   the server did name, whose reload finds the run by its task and needs no such search.
    /// - returns: Whether the chat took the turn over, so it needs no notice. It has not once it
    ///   gave up catching up on its own, and the notice then says why the turn ended.
    func turnLostItsStream(failingWith failure: AgentChatError?, through messageID: String?) -> Bool {
        needsResume = true
        // A turn the server never named a task for is only found again through its message, so its
        // notice waits for what the session's transcript says about that message.
        lostTurn = messageID.map { LostTurn(messageID: $0, failure: failure) }
        guard isInForeground else { return true }
        guard automaticResumeCount < Self.maximumAutomaticResumes else {
            // Out of catch-ups of its own, so the caller reports the turn now. A turn looked for by
            // its message is not reloaded later either: a transcript without that message would take
            // the user's row away, and the notice they are given says what happened.
            lostTurn = nil
            if messageID != nil { needsResume = false }
            return false
        }
        automaticResumeCount += 1
        resumeIfNeeded()
        return true
    }

    /// Says what became of a turn the server has no message for, beside the message the user sent,
    /// which stays on screen so that it can be sent again.
    func appendLostTurn(_ lostTurn: LostTurn) {
        guard let failure = lostTurn.failure else {
            appendTurnEnded(.interrupted)
            return
        }
        appendFailure(failure.localizedDescription)
    }

    func resumeIfNeeded() {
        guard needsResume, session != nil || agentContextID != nil, !isTurnActive,
              transcript != .loading, transcript != .refreshing else { return }
        needsResume = false
        loadTranscript(resuming: true)
    }

    /// Attaches to the session's last turn, whose run is still going on the server. The reply the
    /// transcript showed stays until the first frame, a snapshot of the task, rebuilds it.
    func reattach(to taskID: String) {
        guard session != nil || agentContextID != nil, !isTurnActive else { return }
        let generation = beginTurn(taskID: taskID)
        rebuildsReplyOnFirstEvent = true
        turnTask = Task { [weak self] in
            guard let self else { return }
            do {
                let turn = try await A2ATask.agentTurnStream(
                    from: self.a2aRepository.subscribeToTask(id: taskID)
                )
                let continuation = self.turnContinuation ?? Self.makeContinuation()
                self.turnContinuation = continuation
                await self.follow(turn, for: generation, into: continuation)
            } catch {
                self.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// The first frame of a turn attached to again is a snapshot of the task, which shows the
    /// reply anew: the rows the transcript held for it go. A stream that fails at once shows
    /// nothing, so they stay.
    func rebuildReplyIfFirst(_ event: AgentTurnEvent) {
        guard rebuildsReplyOnFirstEvent else { return }
        if case .failed = event { return }
        rebuildsReplyOnFirstEvent = false
        dropReplyOfLastTurn()
    }

    /// Removes the rows after the last message the user sent: the reply of the turn the chat
    /// attached to again, which that turn's snapshot shows anew under the stream's ids.
    func dropReplyOfLastTurn() {
        let lastMessage = blocks.lastIndex { block in
            if case .userMessage = block { return true }
            return false
        }
        guard let lastMessage else { return }
        blocks.removeSubrange(blocks.index(after: lastMessage)...)
        rebuildSurfaces(keepingTurnsBefore: userMessageCount)
    }

    /// Rebuilds the surfaces of the turns that stay, from the batches that arrived in them, in
    /// order. The reply that was dropped built on a surface an earlier turn made, and its
    /// snapshot builds on it again, so what it left in the store must go first.
    func rebuildSurfaces(keepingTurnsBefore droppedTurn: Int) {
        let kept = appliedA2UIBatches.filter { $0.turn < droppedTurn }
        resetSurfaces()
        for applied in kept {
            surfaceStore.apply(batch: applied.batch.messages)
            appliedA2UIBatches.append(applied)
        }
    }

    // MARK: - Background

    /// The system takes back the time it gave the app in the background. The stream closes, the
    /// agent's run goes on, and the chat catches up once it is in front again.
    func backgroundTimeExpired() {
        guard isTurnActive else { return }
        // A turn the user stopped is not one to catch up with later: it closes as stopped.
        guard !isCancelRequested else { return stopTurn() }
        guard !takeBackHeldSend() else { return }
        let runningTaskID = taskID
        let sentMessageID = turnMessageID
        let knowsTheSession = session != nil || agentContextID != nil
        closeTurnStream()
        if knowsTheSession, runningTaskID != nil {
            needsResume = true
        } else if knowsTheSession, let sentMessageID {
            // The server may have taken the message without ever naming a task for it, which the
            // session's transcript says when the chat is next in front.
            needsResume = true
            lostTurn = LostTurn(messageID: sentMessageID, failure: nil)
        } else {
            // No session, or a message the chat did not name: there is nothing for the server to have.
            appendTurnEnded(.interrupted)
        }
    }

    /// The app streams only a few agent chats at once, and this chat is over that
    /// number. The stream closes the way it does when the background takes its time back: the
    /// agent's run goes on, the chat catches up when it is next in front, and what the stream
    /// delivered so far is written into the local conversation.
    func yieldTurnStream() {
        guard isTurnActive else { return }
        guard !isCancelRequested else { return stopTurn() }
        let runningTaskID = taskID
        let sentMessageID = turnMessageID
        let knowsTheSession = session != nil || agentContextID != nil
        closeTurnStream()
        if knowsTheSession, runningTaskID != nil {
            needsResume = true
        } else if knowsTheSession, let sentMessageID {
            // The transcript says what became of the message when the chat is next in front.
            needsResume = true
            lostTurn = LostTurn(messageID: sentMessageID, failure: nil)
        } else {
            appendTurnEnded(.interrupted)
        }
        endOpenToolRows()
        if !blocks.isEmpty { scheduleMirrorPersistence() }
    }

    /// What a turn's event tells the system the app is still doing in the background.
    static func backgroundPhase(for event: AgentTurnEvent) -> StreamingBackgroundPhase? {
        switch event {
        case .taskStarted, .stateChanged: .thinking
        case .textAppended, .textReplaced, .thoughtAppended, .thoughtReplaced: .responding
        case .toolCall, .toolResult, .a2ui: .usingTools
        case .statusTimestamp, .finished, .failed, .questionAsked, .usageReported: nil
        }
    }
}

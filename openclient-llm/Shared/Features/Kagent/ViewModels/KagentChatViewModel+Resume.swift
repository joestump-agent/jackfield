//
//  KagentChatViewModel+Resume.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// How a chat keeps up with an agent's run it is not streaming: the run goes on on the server
/// when the stream closes, and the chat reloads the session and attaches to it again.
extension KagentChatViewModel {
    /// The catch-ups a chat starts on its own before it waits for the user to come back to it, so
    /// that a server that keeps closing the stream is not asked again and again.
    static let maximumAutomaticResumes = 3

    /// A turn whose stream closed before any frame named the task it runs as, which the chat looks
    /// for in the session's transcript by the message it sent. A transcript that holds that message
    /// shows the turn; one that does not is the server's answer that it never took the message,
    /// which is what `failure` then says.
    struct LostTurn: Equatable {
        /// The A2A id the chat sent the turn's message under.
        let messageID: String
        /// The error the stream failed with, when it failed with one. Nothing means the run simply
        /// went quiet, which the chat reports as an interrupted turn.
        let failure: KagentError?
    }

    // MARK: - Stored transcripts

    /// A stored session's transcript loads once, the first time its chat appears.
    func loadTranscriptIfNeverAsked() {
        if session != nil, transcript == .notLoaded { loadTranscript() }
    }

    func retryTranscript() {
        if case .failed = transcript { loadTranscript() }
    }

    /// Replaces the transcript with the server's, and attaches to the session's last turn when its
    /// run is still going.
    /// - parameter resuming: Whether the chat is catching up with a turn whose stream closed. Its
    ///   rows stay on screen when the load fails, and the chat tries again when it is next in front.
    func loadTranscript(resuming: Bool = false) {
        guard let sessionID = session?.id else { return }
        transcriptTask?.cancel()
        transcript = .loading
        let repository = repository
        let a2aRepository = a2aRepository
        let agentID = agent.id
        transcriptTask = Task { [weak self] in
            do {
                let loaded = if let a2aRepository {
                    try await self?.loadA2ATranscript(contextID: sessionID, repository: a2aRepository)
                        ?? KagentTranscript(entries: [], lastActivityAt: nil)
                } else {
                    try await repository.loadTranscript(sessionID: sessionID, agentID: agentID)
                }
                guard let self, self.session?.id == sessionID, !Task.isCancelled else { return }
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
                self.load(loaded.entries)
                self.transcript = .loaded
                if case .turnRunning(let taskID)? = loaded.entries.last { self.reattach(to: taskID) }
            } catch {
                // A load another one replaced was cancelled, which is not a failure to show.
                guard let self, self.session?.id == sessionID, !Task.isCancelled else { return }
                let failure = error as? KagentError ?? .unknown
                if Self.invalidatesSession(failure) {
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

    // MARK: - Catching up

    /// The app came to the foreground, where a turn that lost its stream catches up, left it,
    /// or had its connection change under it by a wake or a path handoff that never moved. Leaving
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
              let sessionID = session?.id else { return }
        isCheckingActivity = true
        let repository = repository
        let a2aRepository = a2aRepository
        let agentID = agent.id
        let after = latestActivityAt ?? .distantPast
        let generation = turnGeneration
        Task { [weak self] in
            let newest: Date?
            do {
                if let a2aRepository {
                    var query = A2ATaskQuery()
                    query.contextID = sessionID
                    query.statusTimestampAfter = after
                    query.includeArtifacts = false
                    newest = try await a2aRepository.listTasks(query).compactMap { $0.status.timestamp }.max()
                } else {
                    newest = try await repository.latestTaskStatus(sessionID: sessionID, agentID: agentID, after: after)
                }
            } catch {
                self?.isCheckingActivity = false
                return
            }
            guard let self, self.session?.id == sessionID, self.turnGeneration == generation,
                  !Task.isCancelled else {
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
    func turnLostItsStream(failingWith failure: KagentError?, through messageID: String?) -> Bool {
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
        guard needsResume, session != nil, !isTurnActive, transcript != .loading else { return }
        needsResume = false
        loadTranscript(resuming: true)
    }

    /// Attaches to the session's last turn, whose run is still going on the server. The reply the
    /// transcript showed stays until the first frame, a snapshot of the task, rebuilds it.
    func reattach(to taskID: String) {
        guard let sessionID = session?.id, !isTurnActive else { return }
        let repository = repository
        let a2aRepository = a2aRepository
        let agentID = agent.id
        let generation = beginTurn(taskID: taskID)
        rebuildsReplyOnFirstEvent = true
        turnTask = Task { [weak self] in
            do {
                let turn = if let a2aRepository {
                    try await Self.kagentTurnStream(from: a2aRepository.subscribeToTask(id: taskID))
                } else {
                    try await repository.subscribeToTurn(sessionID: sessionID, agentID: agentID, taskID: taskID)
                }
                guard let self else { turn.cancel(); return }
                await self.follow(turn, for: generation)
            } catch {
                self?.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// The first frame of a turn attached to again is a snapshot of the task, which shows the
    /// reply anew: the rows the transcript held for it go. A stream that fails at once shows
    /// nothing, so they stay.
    func rebuildReplyIfFirst(_ event: KagentTurnEvent) {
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
        let runningTaskID = taskID
        let sentMessageID = turnMessageID
        let knowsTheSession = session != nil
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
        let runningTaskID = taskID
        let sentMessageID = turnMessageID
        let knowsTheSession = session != nil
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
    static func backgroundPhase(for event: KagentTurnEvent) -> StreamingBackgroundPhase? {
        switch event {
        case .taskStarted, .stateChanged, .thoughtAppended, .thoughtReplaced: .thinking
        case .textAppended, .textReplaced: .responding
        case .toolCall, .toolResult: .usingTools
        case .a2ui: .responding
        case .questionAsked, .usageReported, .statusTimestamp, .finished, .failed: nil
        }
    }

    nonisolated static func kagentTurnStream(from stream: A2ATurnStream) -> KagentTurnStream {
        KagentTurnStream(cancel: stream.cancel) { continuation in
            for await event in stream.events {
                for mapped in kagentEvents(from: event) { continuation.yield(mapped) }
            }
            continuation.finish()
        }
    }

    /// Maps one event of a turn's A2A stream to the feature events the chat shows. A single A2A
    /// event can carry more than one: a message brings its thinking, its text, a question it waits
    /// on and the usage it reported, and a data part brings a tool call or an A2UI batch.
    nonisolated static func kagentEvents(from event: A2ATurnEvent) -> [KagentTurnEvent] {
        switch event {
        case .taskStarted(let id, let contextID):
            [.taskStarted(id: id, contextID: contextID)]
        case .stateChanged(let state):
            [.stateChanged(kagentState(from: state))]
        case .statusTimestamp(let date):
            [.statusTimestamp(date)]
        case .textAppended(let id, let text):
            [.textAppended(id: id, text: text)]
        case .textReplaced(let id, let text):
            [.textReplaced(id: id, text: text)]
        case .part(let id, let part):
            partEvents(id: id, part: part)
        case .message(let message):
            messageEvents(message: message)
        case .finished(let state):
            [.finished(kagentState(from: state))]
        case .failed(let error):
            [.failed(kagentError(from: error))]
        }
    }

    /// The feature events one stream part carries: a tool call or its result, and an A2UI batch.
    nonisolated private static func partEvents(id: String, part: A2APart) -> [KagentTurnEvent] {
        var events: [KagentTurnEvent] = []
        if case .data(let dataPart) = part, case .object(let fields) = dataPart.data {
            let partType = KagentTurnEventMapper.string(fields[KagentTurnEventMapper.partTypeKey])
            if partType == "function_call" || partType == "function_response",
               let name = KagentTurnEventMapper.string(fields["name"]) {
                let isResult = partType == "function_response"
                let activity = KagentToolActivity(
                    id: id,
                    callID: KagentTurnEventMapper.string(fields["id"]) ?? "",
                    name: name,
                    arguments: KagentTurnEventMapper.boundedJSON(fields[isResult ? "response" : "args"]),
                    response: isResult ? KagentTurnEventMapper.boundedJSON(fields["response"]) : nil
                )
                events.append(isResult ? .toolResult(activity) : .toolCall(activity))
            }
        }
        if KagentTurnEventMapper.isA2UI(part) {
            let messages = KagentTurnEventMapper.a2uiMessages(in: part)
            if !messages.isEmpty {
                let batch = KagentA2UIBatch(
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
    nonisolated private static func messageEvents(message: A2AMessage) -> [KagentTurnEvent] {
        // The chat shows what the user sent as its own row, and a task snapshot repeats that
        // message in its history: a user message here would render a second row, as the agent's.
        guard message.role != .user else { return [] }
        var events: [KagentTurnEvent] = []
        let id = message.messageID
        let thought = KagentTurnEventMapper.thoughtText(of: message.parts)
        if !thought.isEmpty {
            events.append(.thoughtReplaced(id: KagentTurnEventMapper.thoughtID(forArtifact: id), text: thought))
        }
        let text = KagentTurnEventMapper.text(of: message.parts)
        if !text.isEmpty {
            events.append(.textReplaced(id: id, text: text))
        }
        let taskID = message.taskID.isEmpty ? id : message.taskID
        if let request = KagentTurnEventMapper.questionRequest(in: message, taskID: taskID) {
            events.append(.questionAsked(request))
        }
        let usage = KagentTurnEventMapper.taskUsage(in: message.metadata)
            ?? KagentTurnEventMapper.artifactUsage(in: message.metadata)
        if let usage {
            events.append(.usageReported(usage))
        }
        return events
    }

    nonisolated static func kagentState(from state: A2ATaskState) -> KagentTurnState {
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

    nonisolated private static func kagentError(from error: A2AError) -> KagentError {
        KagentError(error)
    }
}

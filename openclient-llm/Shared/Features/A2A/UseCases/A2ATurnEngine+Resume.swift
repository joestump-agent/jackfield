//
//  A2ATurnEngine+Resume.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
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

    func retryTranscript() {
        if case .failed = transcript { loadTranscript() }
    }

    /// Replaces the transcript with the server's, and attaches to the session's last turn when its
    /// run is still going.
    /// - parameter resuming: Whether the chat is catching up with a turn whose stream closed. Its
    ///   rows stay on screen when the load fails, and the chat tries again when it is next in front.
    func loadTranscript(resuming: Bool = false) {
        guard let contextID = session?.id ?? self.contextID else { return }
        transcriptTask?.cancel()
        transcript = .loading
        transcriptTask = Task { [weak self] in
            do {
                guard let self else { return }
                let repository = try await self.activeRepository()
                let loaded = try await repository.loadTranscript(sessionID: contextID, agentID: agentID)
                guard (self.session?.id ?? self.contextID) == contextID, !Task.isCancelled else {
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
                self.load(loaded.entries)
                self.transcript = .loaded
                if case .turnRunning(let taskID)? = loaded.entries.last { self.reattach(to: taskID) }
            } catch {
                // A load another one replaced was cancelled, which is not a failure to show.
                guard let self, (self.session?.id ?? self.contextID) == contextID, !Task.isCancelled else {
                    return
                }
                let failure = error as? KagentError ?? .invalidResponse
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
              let contextID = session?.id ?? self.contextID else { return }
        isCheckingActivity = true
        let after = latestActivityAt ?? .distantPast
        let agentID = agentID
        let generation = turnGeneration
        Task { [weak self] in
            let newest: Date?
            do {
                guard let self else { return }
                let repository = try await self.activeRepository()
                newest = try await repository.latestTaskStatus(
                    sessionID: contextID, agentID: agentID, after: after
                )
            } catch {
                self?.isCheckingActivity = false
                return
            }
            guard let self, (self.session?.id ?? self.contextID) == contextID,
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
        guard needsResume, session != nil || contextID != nil, !isTurnActive,
              transcript != .loading else { return }
        needsResume = false
        loadTranscript(resuming: true)
    }

    /// Attaches to the session's last turn, whose run is still going on the server. The reply the
    /// transcript showed stays until the first frame, a snapshot of the task, rebuilds it.
    func reattach(to taskID: String) {
        guard session != nil || contextID != nil, !isTurnActive else { return }
        let generation = beginTurn(taskID: taskID)
        rebuildsReplyOnFirstEvent = true
        turnTask = Task { [weak self] in
            guard let self else { return }
            do {
                let repository = try await self.activeRepository()
                let turn = try await repository.subscribeToTurn(
                    sessionID: session?.id ?? contextID ?? "", agentID: agentID, taskID: taskID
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
        let knowsTheSession = session != nil || contextID != nil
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
        let knowsTheSession = session != nil || contextID != nil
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
        case .taskStarted, .stateChanged: .thinking
        case .textAppended, .textReplaced, .thoughtAppended, .thoughtReplaced: .responding
        case .toolCall, .toolResult, .a2ui: .usingTools
        case .statusTimestamp, .finished, .failed, .questionAsked, .usageReported: nil
        }
    }

    // MARK: - Transcripts from tasks

    /// Whether the task's history holds the user message sent under this A2A id. A stored message
    /// keeps the id it was sent with, so this is how a chat finds a turn whose stream closed
    /// before any frame named the task it runs as.
    /// - Note: carried on the task itself as an extension of the feature model.
}

extension A2ATask {
    /// Whether the task's history holds the user message sent under this A2A id.
    func holds(messageID: String) -> Bool {
        history.contains { message in
            message.role == .user && message.messageID == messageID
        }
    }
}

extension A2ATurnEngine {
    /// The transcript of the session's tasks, oldest first: each task's history, its status
    /// message, and its artifacts, in the order the transcript shows them.
    static func transcriptEntries(from tasks: [A2ATask]) -> [KagentTranscriptEntry] {
        tasks.flatMap(transcriptEntries(for:))
    }

    /// The entries of one stored task. A task that asked a question parks on it, and a task whose
    /// run is still going reports it, so the chat attaches to the run.
    static func transcriptEntries(for task: A2ATask) -> [KagentTranscriptEntry] {
        var entries: [KagentTranscriptEntry] = []
        for (index, message) in task.history.enumerated() {
            let text = message.text
            guard !text.isEmpty else { continue }
            let id = message.messageID.isEmpty ? "\(task.id)/history/\(index)" : message.messageID
            entries.append(
                .message(
                    id: id, role: message.role == .user ? .user : .agent, text: text,
                    sentAt: Self.messageDate(message, fallback: task.status.timestamp)
                )
            )
        }
        if let statusMessage = task.status.message, statusMessage.role == .agent {
            let text = statusMessage.text
            if !text.isEmpty {
                let id = statusMessage.messageID.isEmpty ? "\(task.id)/status" : statusMessage.messageID
                entries.append(
                    .message(
                        id: id, role: .agent, text: text,
                        sentAt: Self.messageDate(statusMessage, fallback: task.status.timestamp)
                    )
                )
            }
        }
        entries.append(contentsOf: artifactEntries(for: task))
        // The tokens the task used ride its last agent text, where the chat shows them.
        if let usage = Self.storedUsage(for: task) {
            attachStoredUsage(usage, to: &entries)
        }
        let state = KagentTurnState(task.status.state)
        if state.isTerminal, state != .completed {
            entries.append(.turnEnded(id: "\(task.id)/end", state: state))
        } else if state == .submitted || state == .working {
            entries.append(.turnRunning(taskID: task.id))
        }
        return entries
    }

    /// A message's own time when it carries one on its metadata, and the task's status time
    /// otherwise, so a turn's rows keep the times the server gave them.
    private static func messageDate(_ message: A2AMessage, fallback: Date?) -> Date? {
        switch message.metadata["createdAt"] {
        case .string(let wire)?:
            return A2ATimestamp.date(from: wire) ?? fallback
        case .number(let seconds)?:
            return Date(timeIntervalSince1970: seconds)
        default:
            return fallback
        }
    }

    /// The tokens the task used: its own count, or the last model call of its artifacts that
    /// carried one.
    private static func storedUsage(for task: A2ATask) -> TokenUsage? {
        A2ATurnEventMapper.taskUsage(in: task.metadata)
            ?? A2ATurnEventMapper.latestArtifactUsage(in: task.artifacts)
    }

    /// Puts the usage on the last agent message, rebuilding that entry with the usage attached.
    private static func attachStoredUsage(_ usage: TokenUsage, to entries: inout [KagentTranscriptEntry]) {
        guard let index = entries.lastIndex(where: { entry in
            if case .message(_, .agent, _, _, _) = entry { return true }
            return false
        }) else { return }
        guard case .message(let id, let role, let text, let sentAt, _) = entries[index] else { return }
        entries[index] = .message(id: id, role: role, text: text, sentAt: sentAt, usage: usage)
    }

    /// The entries of one stored task's artifacts: their text as messages of the agent, and their
    /// data parts as A2UI batches or tool rows.
    private static func artifactEntries(for task: A2ATask) -> [KagentTranscriptEntry] {
        var entries: [KagentTranscriptEntry] = []
        for artifact in task.artifacts where !artifact.artifactID.isEmpty {
            let text = artifact.parts.compactMap(\.text).joined()
            if !text.isEmpty {
                entries.append(
                    .message(
                        id: "\(task.id):\(artifact.artifactID)", role: .agent, text: text,
                        sentAt: task.status.timestamp
                    )
                )
            }
            for (index, part) in artifact.parts.enumerated() where part.text == nil {
                let partID = artifact.parts.count == 1
                    ? artifact.artifactID
                    : "\(artifact.artifactID)#\(index)"
                if case .data(let dataPart) = part {
                    if isA2UIPart(dataPart) {
                        entries.append(.a2ui(a2uiBatch(id: "\(task.id):\(partID)", part: dataPart)))
                    } else if let activity = toolActivity(partID: partID, dataPart: dataPart) {
                        entries.append(.tool(activity))
                    }
                }
            }
        }
        return entries
    }

    /// Whether a data part is one the A2UI extension defines: its media type names the A2UI JSON.
    nonisolated static func isA2UIPart(_ dataPart: A2ADataPart) -> Bool {
        if case .string(let mimeType)? = dataPart.metadata["mimeType"] {
            return mimeType == "application/a2ui+json"
        }
        return dataPart.mediaType == "application/a2ui+json"
    }

    /// The A2UI batch a data part holds: its messages as JSON, and the surfaces they make or
    /// remove. A part whose data is not a list of messages holds no batch.
    nonisolated static func a2uiBatch(id: String, part dataPart: A2ADataPart) -> KagentA2UIBatch {
        guard let messages = optionalArray(dataPart.data) else {
            return KagentA2UIBatch(id: id, messages: [], surfaceIDs: [])
        }
        let jsonMessages = messages.prefix(256).compactMap { message -> Data? in
            guard case .object = message else { return nil }
            guard let data = try? JSONEncoder().encode(message) else { return nil }
            return data.count <= 1_048_576 ? data : nil
        }
        let created = jsonMessages.compactMap { surfaceID(in: $0, named: "createSurface") }
        let deleted = jsonMessages.compactMap { surfaceID(in: $0, named: "deleteSurface") }
        return KagentA2UIBatch(id: id, messages: jsonMessages, surfaceIDs: created, deletedSurfaceIDs: deleted)
    }

    nonisolated private static func optionalArray(_ value: A2AJSONValue) -> [A2AJSONValue]? {
        guard case .array(let items) = value else { return nil }
        return items
    }

    /// The surface a message makes or removes, when it is the message `key` names and says one.
    nonisolated private static func surfaceID(in message: Data, named key: String) -> String? {
        guard let object = try? JSONDecoder().decode([String: A2AJSONValue].self, from: message),
              case .object(let changed)? = object[key],
              case .string(let id)? = changed["surfaceId"], !id.isEmpty else {
            return nil
        }
        return id
    }

    /// The tool call or result a data part carries: a JSON object naming the tool, with its
    /// arguments and, once it arrived, its response.
    nonisolated static func toolActivity(partID: String, dataPart: A2ADataPart) -> KagentToolActivity? {
        guard case .object(let fields) = dataPart.data,
              case .string(let name)? = fields["name"], !name.isEmpty else { return nil }
        let callID: String
        if case .string(let id)? = fields["id"] {
            callID = id
        } else {
            callID = ""
        }
        let arguments = jsonText(fields["args"]) ?? jsonText(fields["arguments"]) ?? ""
        if let response = fields["response"], !isJSONNull(response) {
            return KagentToolActivity(
                id: partID, callID: callID, name: name, arguments: arguments,
                response: jsonText(response) ?? "", usage: nil
            )
        }
        return KagentToolActivity(
            id: partID, callID: callID, name: name, arguments: arguments, response: nil, usage: nil
        )
    }

    nonisolated private static func jsonText(_ value: A2AJSONValue?) -> String? {
        guard let value, let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    nonisolated private static func isJSONNull(_ value: A2AJSONValue) -> Bool {
        if case .null = value { return true }
        return false
    }
}

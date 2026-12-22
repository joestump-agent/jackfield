//
//  A2ATurnEngine+Send.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import Foundation

/// How a chat recovers from an agent send the server refused to take. An A2A agent declines a
/// message while the session is still dispatching the previous one or held by a lifecycle
/// operation, and both refusals say it may be asked again, so the chat sends the same message
/// under the same id for as long as the bound of waits lasts: an agent accepts a message that
/// opens a task once, and the id is what makes a late-landing attempt and the row already shown
/// one turn. A send that never lands goes back to the composer, and the transcript gives up the
/// row it showed for it, because the server said it took nothing.
extension A2ATurnEngine {
    // MARK: - Refusals

    /// Hands a refused send to its retry, and reads a refusal no pending send claims as the failed
    /// precondition it was before refusals were read: an agent answers an attach to a run that
    /// already ended with the same detail, and that run took its message long ago, so no notice
    /// may say the message went unsent.
    func settleSendRefusal(_ failure: KagentError?, wasCancelled: Bool) -> SendRefusalOutcome {
        guard !wasCancelled, let failure else {
            return .ends(failure)
        }
        // A send the server refused to take is tried again under the same id: an agent answers it
        // with a refusal of the parameters, or with a send-not-accepted that names a pause.
        let retryAfter: TimeInterval?
        switch failure {
        case .failedPrecondition:
            retryAfter = nil
        case .sendNotAccepted(let hint):
            retryAfter = hint
        default:
            return .ends(failure)
        }
        return handleSendRefusal(retryAfter: retryAfter, failingWith: failure) ? .retried : .ends(.failedPrecondition)
    }

    /// Takes over a send the server refused: asks again once the pause is over while the bound
    /// lasts, and hands the message back to the composer when it does not. A session that is not
    /// ready is retried too, on the base pause: its operation usually ends within seconds, and
    /// the refusal itself says the session may take the message later.
    /// - returns: Whether the refusal belongs to a retried send, which the plain end of a turn
    ///   must then not report again.
    func handleSendRefusal(retryAfter: TimeInterval?, failingWith failure: KagentError) -> Bool {
        guard let send = sendRetry, send.messageID == turnMessageID else { return false }
        let delay = send.nextDelay(after: retryAfter)
        guard let contextID = session?.id ?? self.contextID,
              send.waited + delay <= Self.maximumSendRetryWindow else {
            giveUpSend(send, failingWith: failure)
            return true
        }
        var retrying = send
        retrying.attempts += 1
        retrying.delay = delay
        retrying.waited += delay
        sendRetry = retrying
        retrySend(retrying, after: delay, in: contextID)
        return true
    }

    // MARK: - Waiting

    /// The wait between two attempts: a suspension, so the main actor never sleeps, and one a
    /// cancelled wait ends at once for the turn to settle.
    static func awaitSendRetry(seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    // MARK: - Turn teardown

    /// Ends the turn in progress: its stream and task are let go, its rows stop streaming, and
    /// the chat returns to idle. The send retry gives up through it as much as any turn does.
    func clearTurn(succeeded: Bool) {
        // A turn can leave several text rows behind, and none of them is still being written.
        for index in blocks.indices {
            if case .agentText(let id, let text, true, let sentAt, let usage) = blocks[index] {
                blocks[index] = .agentText(id: id, text: text, isStreaming: false, sentAt: sentAt, usage: usage)
            }
        }
        attachTurnUsage()
        streamingBlockID = nil
        activeTurn = nil
        turnTask = nil
        stopStreamWatchdog()
        taskID = nil
        turnMessageID = nil
        sendRetry = nil
        phase = .idle
        rebuildsReplyOnFirstEvent = false
        backgroundUseCase.end(success: succeeded)
    }

    // MARK: - Private

    /// Sends the refused message again once the pause is over, under the same id and beside the
    /// same row: the refusal named no task, so the chat has nothing to re-attach to and asking
    /// again is what a turn still is. The turn keeps its generation, and the user's row stays
    /// because the message may still land under it.
    private func retrySend(_ send: PendingSend, after delay: TimeInterval, in contextID: String) {
        turnFailure = nil
        turnOutcome = nil
        turnUsage = nil
        taskID = nil
        phase = .sending
        let generation = turnGeneration
        turnTask = Task { [weak self] in
            guard let self else { return }
            await self.sendRetryWait(delay)
            guard self.turnGeneration == generation, self.sendRetry?.messageID == send.messageID else { return }
            if Task.isCancelled {
                // Stopped during the pause: the turn ends as a send stopped before the server
                // took it does, notice and all.
                self.turnDidEnd(for: generation, failingWith: CancellationError())
                return
            }
            do {
                let repository = try await self.activeRepository()
                let turn = try await repository.streamTurn(
                    sessionID: contextID, agentID: self.agentID, text: send.text, messageID: send.messageID
                )
                guard self.turnGeneration == generation else {
                    turn.cancel()
                    return
                }
                let continuation = self.turnContinuation ?? Self.makeContinuation()
                self.turnContinuation = continuation
                await self.follow(turn, for: generation, into: continuation)
            } catch {
                self.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// Hands a message the server never took back where it came from: the row shown for it goes,
    /// the composer gets the draft again, and a notice says why the send did not land.
    private func giveUpSend(_ send: PendingSend, failingWith failure: KagentError) {
        clearTurn(succeeded: false)
        blocks.removeAll { $0.id == send.messageID }
        draft = send.draft
        appendFailure(failure.localizedDescription)
    }
}

extension A2ATurnEngine {
    // MARK: - ChatTurnEngine

    /// Starts a turn for the request and streams its events until the turn completes, fails, or
    /// is stopped. The turn is sent as one A2A message under the id of the user message the chat
    /// shows for it, which is what a lost turn is found by.
    func startTurn(_ request: ChatTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.runTurn(request, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            turnTask = task
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Stops the turn under way, keeping whatever it delivered so far.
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
        let sessionID = session?.id ?? contextID ?? ""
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
                let state = try await repository.cancelTurn(
                    sessionID: sessionID, agentID: agentID, taskID: taskID
                )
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

    /// Resumes a turn whose stream ended before the turn completed.
    func resumeTurn() async {
        resumeIfNeeded()
    }

    /// Answers the question a turn asked with the user's reply.
    func answer(questionID: UUID, text: String) {
        send(.submitted([text]))
    }

    // MARK: - Sending

    func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        // A send the server never takes returns to the composer exactly as the user typed it.
        let typed = draft
        draft = ""
        automaticResumeCount = 0
        // The chat names the message it sends: that id is what a turn whose stream closed before
        // the server named its task is still found by in the session's transcript.
        let messageID = UUID().uuidString
        beginTurn(messageID: messageID)
        blocks.append(.userMessage(id: messageID, text: text, sentAt: Date()))
        sendRetry = PendingSend(draft: typed, text: text, messageID: messageID)
        let generation = turnGeneration
        turnTask = Task { [weak self] in
            guard let self else { return }
            do {
                let repository = try await self.activeRepository()
                let target: String
                if let existingSessionID = self.session?.id {
                    target = existingSessionID
                } else {
                    let created = try await repository.createSession(
                        agentID: self.agentID, name: Self.sessionName(for: text)
                    )
                    guard self.adopt(created, for: generation) else { return }
                    target = created.id
                    // A stop that lost the race with the answer must not send the message.
                    try Task.checkCancellation()
                }
                let turn = try await repository.streamTurn(
                    sessionID: target, agentID: self.agentID, text: text, messageID: messageID
                )
                guard self.turnGeneration == generation else {
                    turn.cancel()
                    return
                }
                let continuation = self.turnContinuation ?? Self.makeContinuation()
                self.turnContinuation = continuation
                await self.follow(turn, for: generation, into: continuation)
            } catch {
                self.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// Takes the session a turn created, unless the turn was left while it was being created.
    private func adopt(_ created: KagentSessionSummary, for generation: Int) -> Bool {
        guard turnGeneration == generation else { return false }
        session = created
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

    /// A continuation of its own, for a turn started outside the chat view model's stream.
    static func makeContinuation() -> AsyncThrowingStream<AgentEvent, Error>.Continuation {
        let (_, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        return continuation
    }

    /// Starts a turn: shows what the user sent and counts the generation its tasks act under.
    /// - parameter messageID: The A2A id to send the message under, which the chat keeps so that it
    ///   can look its own message up in a transcript. Without one the row takes an id of its own, as
    ///   answering a question does: the engine names that message, so it has nothing to look for.
    /// - parameter taskID: The task a turn attached to again runs as, known before its first frame.
    /// - returns: The generation the turn acts under.
    @discardableResult
    func beginTurn(messageID: String? = nil, taskID: String? = nil) -> Int {
        phase = .sending
        self.taskID = taskID
        turnMessageID = messageID
        lostTurn = nil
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

    /// The context the chat's turns run in: the open session's id, or one named by the chat's
    /// first turn, which A2A needs no call to make.
    func currentContextID() -> String {
        if let sessionID = session?.id { return sessionID }
        if let contextID { return contextID }
        let contextID = UUID().uuidString
        self.contextID = contextID
        return contextID
    }

    /// Runs one turn of the chat view model's stream: shows the user's message, sends it, and
    /// follows the stream until the turn ends.
    private func runTurn(
        _ request: ChatTurnRequest,
        into continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        turnContinuation = continuation
        let userMessage = request.messages.last(where: { $0.role == .user })
        let text = (userMessage?.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let messageID = userMessage?.id.uuidString ?? UUID().uuidString
        automaticResumeCount = 0
        beginTurn(messageID: messageID)
        blocks.append(.userMessage(id: messageID, text: text, sentAt: userMessage?.timestamp ?? Date()))
        sendRetry = PendingSend(draft: userMessage?.content ?? text, text: text, messageID: messageID)
        let generation = turnGeneration
        let repository = try await activeRepository()
        let target: String
        if let existingSessionID = session?.id {
            target = existingSessionID
        } else {
            let created = try await repository.createSession(agentID: agentID, name: Self.sessionName(for: text))
            guard adopt(created, for: generation) else { throw CancellationError() }
            target = created.id
        }
        let turn = try await repository.streamTurn(
            sessionID: target, agentID: agentID, text: text, messageID: messageID
        )
        guard turnGeneration == generation else {
            turn.cancel()
            return
        }
        await follow(turn, for: generation, into: continuation)
    }

    /// Assembles the A2A send of one turn: the user's text, its attachments as file parts, and the
    /// renderer's A2UI capabilities on the message.
    func makeSendRequest(
        request: ChatTurnRequest? = nil,
        text: String,
        messageID: String,
        contextID: String,
        taskID: String = ""
    ) -> A2ASendRequest {
        var parts: [A2APart] = [.text(A2ATextPart(text: text, mediaType: "text/plain", metadata: [:]))]
        if let userMessage = request?.messages.last(where: { $0.role == .user }) {
            parts += userMessage.attachments.compactMap { attachment in
                guard let data = attachment.transientData else { return nil }
                return A2APart.file(A2AFilePart(
                    content: .bytes(data), filename: attachment.fileName,
                    mediaType: attachment.mimeType, metadata: [:]
                ))
            }
        }
        let message = A2AMessage(
            messageID: messageID, contextID: contextID, taskID: taskID, role: .user, parts: parts,
            metadata: Self.a2uiRendererMetadata(), extensions: [], referenceTaskIDs: []
        )
        return A2ASendRequest(message)
    }

    /// The A2UI renderer capabilities the message advertises, keyed by protocol version.
    static func a2uiRendererMetadata() -> [String: A2AJSONValue] {
        guard !JackfieldCatalog.catalogIDs.isEmpty else { return [:] }
        return [
            "a2uiRendererCapabilities": .object([
                A2UISurfaceStore.protocolVersion.rawValue: .object([
                    "supportedCatalogIds": .array(JackfieldCatalog.catalogIDs.map { .string($0) })
                ])
            ])
        ]
    }

}

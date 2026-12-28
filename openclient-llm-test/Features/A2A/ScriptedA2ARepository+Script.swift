//
//  ScriptedA2ARepository+Script.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// The scripts a test writes before it drives a turn: what each call answers with, and which
/// calls stay held so the test can time them.
extension ScriptedA2ARepository {
    // MARK: - Turns

    /// The events the next `startTurn` delivers, and whether its stream then stays open.
    func willStream(events: [A2ATurnEvent], keepingStreamOpen: Bool = false) {
        lock.withLock {
            nextTurn = TurnScript(events: events, keepsStreamOpen: keepingStreamOpen)
            turnScripts = []
        }
    }

    /// The events of the next sends, one script per `startTurn` call; the last one answers every
    /// later call. A refused send is tried again, and each attempt reads the next script.
    func willStreamTurns(events: [[A2ATurnEvent]]) {
        lock.withLock { turnScripts = events.map { TurnScript(events: $0) } }
    }

    /// The events of the next `subscribeToTask`, and whether its stream then stays open. Each call
    /// takes the next script; the last one answers every later call.
    func willSubscribe(events: [A2ATurnEvent], keepingStreamOpen: Bool = false) {
        lock.withLock { subscriptions.append(TurnScript(events: events, keepsStreamOpen: keepingStreamOpen)) }
    }

    /// Fails every stream still open, as a network that drops does.
    func dropOpenStreams(failingWith error: A2AError) {
        let held = lock.withLock {
            if unregisteredStreams > 0 { earlyDrop = error }
            defer { heldStreams = [] }
            return heldStreams
        }
        for stream in held {
            stream.continuation.yield(.failed(error))
            stream.continuation.finish()
            stream.release.finish()
        }
        let agentHeld = lock.withLock {
            defer { heldAgentStreams = [] }
            return heldAgentStreams
        }
        for heldStream in agentHeld {
            if let result = KagentTurnFixtures.result(for: .failed(Self.agentTurnError(from: error))) {
                heldStream.continuation.yield(result)
            }
            heldStream.continuation.finish()
            heldStream.release.finish()
        }
    }

    // MARK: - Transcripts and listings

    /// The tasks `listTasks` answers with for one context, which is the transcript a reopened
    /// session reads.
    func willLoad(tasks: [A2ATask], for contextID: String) {
        lock.withLock { taskTranscripts[contextID] = tasks }
    }

    /// The transcript `loadTranscript` answers with for one session, and the newest activity the
    /// server holds for it.
    func willLoad(
        transcript: [AgentTranscriptEntry], for sessionID: String,
        lastActivityAt: Date? = nil
    ) {
        lock.withLock {
            entryTranscripts[sessionID] = transcript
            transcriptActivity[sessionID] = lastActivityAt
        }
    }

    /// The tasks a listing that narrows to no context answers with.
    func willList(tasks: [A2ATask]) {
        lock.withLock { listedTasks = tasks }
    }

    /// The sessions `listSessions` answers with.
    func willList(sessions: [A2AContextSummary]) {
        lock.withLock {
            self.sessions = sessions
            listSessionsError = nil
        }
    }

    /// The agents `listAgents` answers with. Unscripted, it answers none.
    func willList(agents: [A2AAgentSummary]) {
        lock.withLock { listedAgents = agents }
    }

    /// What the next activity check answers: the newest status timestamp it found, or `nil` when
    /// the session has nothing newer than what the chat asked for.
    func willFindActivity(_ newestStatus: Date?) {
        lock.withLock { activityAnswers.append((newest: newestStatus, error: nil)) }
    }

    func willFailActivityCheck(with error: A2AError) {
        lock.withLock { activityAnswers.append((newest: nil, error: error)) }
    }

    func willFailLoad(with error: A2AError) {
        lock.withLock { transcriptError = Self.agentTurnError(from: error) }
    }

    func willFailTranscript(with error: AgentChatError) {
        lock.withLock { transcriptError = error }
    }

    func willLoadAgain() {
        lock.withLock { transcriptError = nil }
    }

    func willLoadTranscriptAgain() {
        lock.withLock { transcriptError = nil }
    }

    func willFailCancel(with error: AgentChatError) {
        lock.withLock { cancelError = error }
    }

    /// The state `cancelTask` says the server left the task in.
    func willAnswerCancel(with state: A2ATaskState) {
        lock.withLock { cancelState = state }
    }

    /// Keeps the next `cancelTask` unanswered until `releaseCancel()`, as a slow server does. Only
    /// that call waits: a later one is answered at once.
    func willHoldCancel() {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        lock.withLock { cancelGate = (stream, continuation) }
    }

    func releaseCancel() {
        lock.withLock {
            (takenCancelRelease ?? cancelGate?.release)?.finish()
            takenCancelRelease = nil
            cancelGate = nil
        }
    }

    // MARK: - Sessions and agents

    /// The session `createSession` returns; `nil` makes it fail.
    func willCreate(session: A2AContextSummary?) {
        lock.withLock { sessionToCreate = session }
    }

    /// Keeps the next `createSession` in flight until the caller is cancelled, as a slow call is.
    func willHoldCreateSession() {
        lock.withLock { createGate = AsyncStream<Void> { _ in } }
    }

    /// Keeps the next `listSessions` in flight until `releaseListSessions()` or its caller's
    /// cancellation, as a slow server is. One that ends by cancellation is counted in
    /// `recordedCancelledListSessions`.
    func willHoldListSessions() {
        lock.withLock { listSessionsGate = ListSessionsGate() }
    }

    func releaseListSessions() {
        let gate = lock.withLock {
            let held = listSessionsGate ?? heldListSessionsGate
            listSessionsGate = nil
            heldListSessionsGate = nil
            return held
        }
        Task { await gate?.release() }
    }

    func willFailListSessions(with error: AgentChatError) {
        lock.withLock { listSessionsError = error }
    }

    func willFailDeleteSession(with error: AgentChatError) {
        lock.withLock { deleteError = error }
    }

    /// What `getSession` throws for any id; `nil` answers `notFound`, as a server that holds
    /// no session does.
    func willFailGetSession(with error: AgentChatError?) {
        lock.withLock { getSessionError = error }
    }

    /// What `activeSessions` answers for one agent. Unscripted, it answers none.
    func willReport(activeSessions: [A2AActiveContext], for agentID: String) {
        lock.withLock {
            activeSessionsScript[agentID] = activeSessions
            activeSessionsErrors[agentID] = nil
        }
    }

    /// Fails `activeSessions` for one agent, or for every agent when none is named.
    func willFailActiveSessions(agentID: String? = nil, with error: AgentChatError) {
        let key = agentID ?? Self.everyAgent
        lock.withLock { activeSessionsErrors[key] = error }
    }

    /// Holds every `activeSessions` read until `releaseActiveSessions()`, as a slow server does.
    func willHoldActiveSessions() {
        lock.withLock { activeSessionsGate = ActiveSessionsGate() }
    }

    /// Ends the holding after the reads already in flight, which stay held.
    func willHoldOnlyActiveSessionsInFlight() {
        lock.withLock { activeSessionsGate = nil }
    }

    func releaseActiveSessions() async {
        let gate = lock.withLock { activeSessionsGate }
        await gate?.release()
    }

    /// The agent key `willFailActiveSessions` uses to fail a read of any agent.
    static let everyAgent = "*"
}

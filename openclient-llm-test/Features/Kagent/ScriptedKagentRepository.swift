//
//  ScriptedKagentRepository.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
@testable import openclient_llm

/// `KagentRepository` double that records calls and answers from a script. Streams are built
/// from `KagentTurnEvent`s; one left open keeps the turn running until the view model stops it.
///
/// Safety: every stored property is only read or written inside `lock.withLock`, from the test's
/// main actor and from the view model's tasks alike.
final class ScriptedKagentRepository: KagentRepository, @unchecked Sendable {
    // MARK: - Types

    struct SentTurn: Equatable {
        let sessionID: String
        let agentID: String
        let text: String
        /// The A2A id the view model chose for the message, which is what a transcript that holds it
        /// is found by.
        let messageID: String
    }

    struct AnsweredQuestion: Equatable {
        let sessionID: String
        let agentID: String
        let request: KagentQuestionRequest
        let answers: [KagentQuestionAnswer]
    }

    struct CancelledRun: Equatable {
        let sessionID: String
        let agentID: String
        let taskID: String
    }

    private struct TurnScript {
        var events: [KagentTurnEvent] = []
        var keepsStreamOpen = false
    }

    // MARK: - Properties

    private let lock = NSLock()
    private var calls: [String] = []
    private var createdNames: [String] = []
    private var streamedTurns: [SentTurn] = []
    private var cancelledRuns: [CancelledRun] = []
    private var answeredQuestions: [AnsweredQuestion] = []
    private var listedAgentIDs: [String?] = []
    private var isStreamCancelled = false
    private var heldContinuations: [(continuation: AsyncStream<KagentTurnEvent>.Continuation, release: AsyncStream<Void>.Continuation)] = []
    private var sessionToCreate: KagentSessionSummary?
    private var createGate: AsyncStream<Void>?
    /// Armed by a test, and taken by the next `listSessions` call, which `heldListSessionsGate`
    /// then releases.
    private var listSessionsGate: ListSessionsGate?
    private var heldListSessionsGate: ListSessionsGate?
    private var cancelledListSessions = 0
    private var sessions: [KagentSessionSummary] = []
    private var getSessionError: KagentError?
    private var listSessionsError: KagentError?
    private var deletedSessionIDs: [String] = []
    private var deleteError: KagentError?
    private var listedAgents: [KagentAgentSummary] = []
    private var activeSessionsScript: [String: [KagentActiveSession]] = [:]
    private var activeSessionsErrors: [String: KagentError] = [:]
    private var activeSessionAgentIDs: [String] = []
    private var inFlightActiveSessions = 0
    private var peakConcurrentActiveSessions = 0
    private var activeSessionsGate: ActiveSessionsGate?
    private var transcripts: [String: [KagentTranscriptEntry]] = [:]
    private var transcriptActivity: [String: Date?] = [:]
    private var transcriptError: KagentError?
    private var activityAnswers: [(newest: Date?, error: KagentError?)] = []
    private var activityChecks: [Date] = []
    private var cancelError: KagentError?
    private var cancelState = KagentTurnState.cancelled
    private var cancelGate: (stream: AsyncStream<Void>, release: AsyncStream<Void>.Continuation)?
    /// The release of a held cancel a call already took, which `releaseCancel()` ends.
    private var takenCancelRelease: AsyncStream<Void>.Continuation?
    private var nextTurn = TurnScript()
    private var turnScripts: [TurnScript] = []
    private var subscriptions: [TurnScript] = []
    private var subscribedTaskIDs: [String] = []

    var recordedCalls: [String] {
        lock.withLock { calls }
    }

    var recordedSessionNames: [String] {
        lock.withLock { createdNames }
    }

    var recordedTurns: [SentTurn] {
        lock.withLock { streamedTurns }
    }

    var recordedAnswers: [AnsweredQuestion] {
        lock.withLock { answeredQuestions }
    }

    var recordedCancelledRuns: [CancelledRun] {
        lock.withLock { cancelledRuns }
    }

    /// The sessions `deleteSession` was asked to delete, in call order.
    var recordedDeletedSessionIDs: [String] {
        lock.withLock { deletedSessionIDs }
    }

    var recordedListedAgentIDs: [String?] {
        lock.withLock { listedAgentIDs }
    }

    var isClientStreamCancelled: Bool {
        lock.withLock { isStreamCancelled }
    }

    /// The tasks `subscribeToTurn` attached to, in call order.
    var recordedSubscribedTaskIDs: [String] {
        lock.withLock { subscribedTaskIDs }
    }

    /// The `after` the `latestTaskStatus` checks asked for, in call order.
    var recordedActivityChecks: [Date] {
        lock.withLock { activityChecks }
    }

    // MARK: - Script

    /// The session `createSession` returns; `nil` makes it fail.
    func willCreate(session: KagentSessionSummary?) {
        lock.withLock { sessionToCreate = session }
    }

    /// Keeps the next `createSession` in flight until the caller is cancelled, as a slow call is.
    func willHoldCreateSession() {
        lock.withLock { createGate = AsyncStream { _ in } }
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

    /// How many held `listSessions` calls ended by their caller's cancellation.
    var recordedCancelledListSessions: Int {
        lock.withLock { cancelledListSessions }
    }

    func willList(sessions: [KagentSessionSummary]) {
        lock.withLock {
            self.sessions = sessions
            listSessionsError = nil
        }
    }

    func willFailListSessions(with error: KagentError) {
        lock.withLock { listSessionsError = error }
    }

    func willFailDeleteSession(with error: KagentError) {
        lock.withLock { deleteError = error }
    }

    func willLoad(
        transcript: [KagentTranscriptEntry], for sessionID: String,
        lastActivityAt: Date? = nil
    ) {
        lock.withLock {
            transcripts[sessionID] = transcript
            transcriptActivity[sessionID] = lastActivityAt
        }
    }

    /// What the next `latestTaskStatus` answers: the newest status timestamp it found, or `nil`
    /// when the session has nothing newer than what the chat asked for.
    func willFindActivity(_ newestStatus: Date?) {
        lock.withLock { activityAnswers.append((newest: newestStatus, error: nil)) }
    }

    func willFailActivityCheck(with error: KagentError) {
        lock.withLock { activityAnswers.append((newest: nil, error: error)) }
    }

    func willFailTranscript(with error: KagentError) {
        lock.withLock { transcriptError = error }
    }

    func willLoadTranscriptAgain() {
        lock.withLock { transcriptError = nil }
    }

    func willFailCancel(with error: KagentError) {
        lock.withLock { cancelError = error }
    }

    /// The state `cancelTurn` says the server left the task in.
    func willAnswerCancel(with state: KagentTurnState) {
        lock.withLock { cancelState = state }
    }

    /// Keeps the next `cancelTurn` unanswered until `releaseCancel()`, as a slow server does. Only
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

    /// The events the next `streamTurn` delivers, and whether its stream then stays open.
    func willStream(events: [KagentTurnEvent], keepingStreamOpen: Bool = false) {
        lock.withLock {
            nextTurn = TurnScript(events: events, keepsStreamOpen: keepingStreamOpen)
            turnScripts = []
        }
    }

    /// The events of the next sends, one script per `streamTurn` call; the last one answers every
    /// later call. A refused send is tried again, and each attempt reads the next script.
    func willStreamTurns(events: [[KagentTurnEvent]]) {
        lock.withLock { turnScripts = events.map { TurnScript(events: $0) } }
    }

    /// The events of the next `subscribeToTurn`, and whether its stream then stays open. Each call
    /// takes the next script; the last one answers every later call.
    func willSubscribe(events: [KagentTurnEvent], keepingStreamOpen: Bool = false) {
        lock.withLock { subscriptions.append(TurnScript(events: events, keepsStreamOpen: keepingStreamOpen)) }
    }

    /// Fails every stream still open, as a network that drops does.
    func dropOpenStreams(failingWith error: KagentError) {
        let held = lock.withLock {
            defer { heldContinuations = [] }
            return heldContinuations
        }
        for heldStream in held {
            if let result = KagentTurnFixtures.result(for: .failed(error)) { heldStream.continuation.yield(result) }
            heldStream.continuation.finish()
            heldStream.release.finish()
        }
    }

    // MARK: - KagentRepository

    func currentUser() async throws -> KagentUser {
        record("currentUser")
        return KagentUser(id: "user-1", label: "joe")
    }

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] {
        lock.withLock { calls.append("listAgents") }
        return lock.withLock { listedAgents }
    }

    func getAgent(id: String) async throws -> KagentAgentDetail {
        throw KagentError.notFound
    }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] {
        let script = lock.withLock {
            calls.append("listSessions")
            listedAgentIDs.append(agentID)
            let gate = listSessionsGate
            listSessionsGate = nil
            heldListSessionsGate = gate
            return (error: listSessionsError, sessions: sessions, gate: gate)
        }
        if let gate = script.gate {
            // The wait ends when the caller is cancelled or the test releases the gate.
            await withTaskCancellationHandler {
                await gate.wait()
            } onCancel: {
                Task { await gate.release() }
            }
            if Task.isCancelled {
                lock.withLock { cancelledListSessions += 1 }
                throw KagentError.cancelled
            }
        }
        if let error = script.error { throw error }
        return script.sessions
    }

    /// What `getSession` throws for any id; `nil` answers `notFound`, as a server that holds
    /// no session does.
    func willFailGetSession(with error: KagentError?) {
        lock.withLock { getSessionError = error }
    }

    func getSession(id: String) async throws -> KagentSessionSummary {
        throw lock.withLock { getSessionError ?? .notFound }
    }

    func deleteSession(id: String) async throws {
        record("deleteSession")
        lock.withLock { deletedSessionIDs.append(id) }
        if let error = lock.withLock({ deleteError }) { throw error }
    }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        let (session, gate) = lock.withLock {
            calls.append("createSession")
            createdNames.append(name)
            return (sessionToCreate, createGate)
        }
        if let gate {
            // Nothing ever arrives: the wait ends when the caller's task is cancelled, and the
            // call then fails the way the API client reports a cancelled call.
            for await _ in gate {}
            throw KagentError.cancelled
        }
        guard let session else { throw KagentError.unavailable }
        return session
    }

    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> KagentTurnStream {
        let script = lock.withLock {
            calls.append("streamTurn")
            streamedTurns.append(
                SentTurn(sessionID: sessionID, agentID: agentID, text: text, messageID: messageID)
            )
            if turnScripts.count > 1 { return turnScripts.removeFirst() }
            return turnScripts.first ?? nextTurn
        }
        return stream(for: script)
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        let script = lock.withLock {
            calls.append("answerQuestion")
            answeredQuestions.append(
                AnsweredQuestion(sessionID: sessionID, agentID: agentID, request: request, answers: answers)
            )
            return nextTurn
        }
        return stream(for: script)
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        let script = lock.withLock {
            calls.append("subscribeToTurn")
            subscribedTaskIDs.append(taskID)
            return subscriptions.count > 1 ? subscriptions.removeFirst() : subscriptions.first ?? TurnScript()
        }
        return stream(for: script)
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        let script = lock.withLock {
            calls.append("cancelTurn")
            cancelledRuns.append(CancelledRun(sessionID: sessionID, agentID: agentID, taskID: taskID))
            let held = cancelGate
            cancelGate = nil
            takenCancelRelease = held?.release
            return (error: cancelError, state: cancelState, gate: held?.stream)
        }
        if let gate = script.gate {
            for await _ in gate {}
        }
        if let error = script.error { throw error }
        return script.state
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        let script = lock.withLock {
            calls.append("loadTranscript")
            let activity = transcriptActivity[sessionID] ?? nil
            return (error: transcriptError, entries: transcripts[sessionID] ?? [], activity: activity)
        }
        if let error = script.error { throw error }
        return KagentTranscript(entries: script.entries, lastActivityAt: script.activity)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? {
        let answer = lock.withLock {
            calls.append("latestTaskStatus")
            activityChecks.append(after)
            return activityAnswers.count > 1 ? activityAnswers.removeFirst() : activityAnswers.first
        }
        if let error = answer?.error { throw error }
        return answer?.newest
    }

    // MARK: - Private

    private func stream(for script: TurnScript) -> KagentTurnStream {
        let repository = self
        return KagentTurnStream(cancel: { repository.noteStreamCancelled() }) { continuation in
            for event in script.events {
                if let result = KagentTurnFixtures.result(for: event) { continuation.yield(result) }
            }
            guard script.keepsStreamOpen else { return }
            // The stream stays open until the test drops it, as a run that is still going does.
            let (gate, release) = AsyncStream<Void>.makeStream()
            repository.holdOpen(continuation: continuation, release: release)
            for await _ in gate {}
        }
    }

    private func record(_ call: String) {
        lock.withLock { calls.append(call) }
    }

    private func holdOpen(
        continuation: AsyncStream<KagentTurnEvent>.Continuation, release: AsyncStream<Void>.Continuation
    ) {
        lock.withLock { heldContinuations.append((continuation: continuation, release: release)) }
    }

    private func noteStreamCancelled() {
        lock.withLock { isStreamCancelled = true }
    }
}

// MARK: - Active sessions

/// Which sessions are running or waiting, kept apart from the turn script the rest of the double
/// carries.
extension ScriptedKagentRepository {
    /// The agent key `willFailActiveSessions` uses to fail a read of any agent.
    static let everyAgent = "*"

    /// The agents `activeSessions` asked about, in call order.
    var recordedActiveSessionAgentIDs: [String] {
        lock.withLock { activeSessionAgentIDs }
    }

    /// The most `activeSessions` reads that ran at the same time, which is what the tab's bound on
    /// asking about agents shows up as.
    var recordedPeakConcurrentActiveSessions: Int {
        lock.withLock { peakConcurrentActiveSessions }
    }

    /// The agents `listAgents` answers with. Unscripted, it answers none, as it always did.
    func willList(agents: [KagentAgentSummary]) {
        lock.withLock { listedAgents = agents }
    }

    /// What `activeSessions` answers for one agent. Unscripted, it answers none.
    func willReport(activeSessions: [KagentActiveSession], for agentID: String) {
        lock.withLock {
            activeSessionsScript[agentID] = activeSessions
            activeSessionsErrors[agentID] = nil
        }
    }

    /// Fails `activeSessions` for one agent, or for every agent when none is named.
    func willFailActiveSessions(agentID: String? = nil, with error: KagentError) {
        let key = agentID ?? Self.everyAgent
        lock.withLock { activeSessionsErrors[key] = error }
    }

    /// Holds every `activeSessions` read until `releaseActiveSessions()`, as a slow server does, so
    /// a test can count how many agents are asked at once. A test that holds reads releases them.
    func willHoldActiveSessions() {
        lock.withLock { activeSessionsGate = ActiveSessionsGate() }
    }

    /// Ends the holding after the reads already in flight, which stay held: a read that begins
    /// later is answered at once.
    func willHoldOnlyActiveSessionsInFlight() {
        lock.withLock { activeSessionsGate = nil }
    }

    func releaseActiveSessions() async {
        let gate = lock.withLock { activeSessionsGate }
        await gate?.release()
    }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] {
        let script = lock.withLock {
            calls.append("activeSessions")
            activeSessionAgentIDs.append(agentID)
            inFlightActiveSessions += 1
            peakConcurrentActiveSessions = max(peakConcurrentActiveSessions, inFlightActiveSessions)
            let gate = activeSessionsGate
            let error = activeSessionsErrors[agentID] ?? activeSessionsErrors[Self.everyAgent]
            return (gate: gate, error: error, sessions: activeSessionsScript[agentID])
        }
        if let gate = script.gate { await gate.wait() }
        lock.withLock { inFlightActiveSessions -= 1 }
        if let error = script.error { throw error }
        return script.sessions ?? []
    }
}

/// Lets a test hold every `activeSessions` read it likes until it releases them, which is how it
/// counts how many agents the tab asks at once. Each wait takes its own signal, so a read held
/// before the release and one started after it both end.
actor ActiveSessionsGate {
    private var signals: [AsyncStream<Void>.Continuation] = []
    private var isReleased = false

    func wait() async {
        guard !isReleased else { return }
        let (stream, signal) = AsyncStream<Void>.makeStream()
        signals.append(signal)
        for await _ in stream {}
    }

    func release() {
        isReleased = true
        signals.forEach { $0.finish() }
        signals = []
    }
}

/// Lets a test hold a `listSessions` call until it is released or its caller is cancelled.
actor ListSessionsGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isReleased = false

    func wait() async {
        guard !isReleased else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        guard !isReleased else { return }
        isReleased = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

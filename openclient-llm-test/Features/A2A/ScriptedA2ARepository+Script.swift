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

    /// The agent the repository serves, which sent turns and answers are recorded under.
    func willServe(agentID: String) {
        lock.withLock { self.agentID = agentID }
    }
    /// The events the next `startTurn` delivers, as the client maps a stream to them, and
    /// whether its stream then stays open.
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

    /// The events of the next sends, each stream but the last staying open: a run a later message
    /// has to stop first.
    func willStreamTurnsHeldOpenUntilTheLast(events: [[A2ATurnEvent]]) {
        lock.withLock {
            turnScripts = events.enumerated().map { index, script in
                TurnScript(events: script, keepsStreamOpen: index < events.count - 1)
            }
        }
    }

    /// Delivers one more event on the stream held open most recently, once it is registered: the
    /// chat says it is streaming before then, and an event sent in that gap would be lost.
    func deliver(_ event: A2ATurnEvent) async {
        while lock.withLock({ unregisteredStreams > 0 }) { await Task.yield() }
        lock.withLock { heldStreams.last }?.continuation.yield(event)
    }

    /// The events the next `subscribeToTask` delivers, and whether its stream then stays open.
    /// Each call takes the next script; the last one answers every later call.
    func willSubscribe(events: [A2ATurnEvent], keepingStreamOpen: Bool = false) {
        lock.withLock { subscriptions.append(TurnScript(events: events, keepsStreamOpen: keepingStreamOpen)) }
    }
    /// The events the next `startTurn` delivers as the chat reads them, and whether its stream
    /// then stays open. The double maps them to what the client would have delivered them from.
    func willStream(agentEvents: [AgentTurnEvent], keepingStreamOpen: Bool = false) {
        lock.withLock {
            nextTurn = TurnScript(agentEvents: agentEvents, keepsStreamOpen: keepingStreamOpen)
            turnScripts = []
        }
    }
    /// The events of the next sends as the chat reads them, one script per `startTurn` call.
    func willStreamTurns(agentEvents: [[AgentTurnEvent]]) {
        lock.withLock { turnScripts = agentEvents.map { TurnScript(agentEvents: $0) } }
    }
    /// The events the next `subscribeToTask` delivers as the chat reads them.
    func willSubscribe(agentEvents: [AgentTurnEvent], keepingStreamOpen: Bool = false) {
        lock.withLock {
            subscriptions.append(TurnScript(agentEvents: agentEvents, keepsStreamOpen: keepingStreamOpen))
        }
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
    }

    // MARK: - Contexts and transcripts

    /// The context the server puts a new chat's first message in, which the first frame of the
    /// turn names. Unscripted, each script's own `taskStarted` says it.
    func willNameContext(_ contextID: String) {
        lock.withLock { namedContext = contextID }
    }

    /// The transcript `listTasks` answers with for one context, which is what a reopened session
    /// reads, and the newest activity the server holds for it. The entries become the tasks the
    /// stored transcript is read from. A failure scripted with `willFailTranscript(with:)` stands
    /// until `willLoadTranscriptAgain()`.
    func willLoad(transcript: [AgentTranscriptEntry], for sessionID: String, lastActivityAt: Date? = nil) {
        lock.withLock {
            taskTranscripts[sessionID] = ScriptedA2AFixtures.tasks(
                for: transcript, contextID: sessionID, lastActivityAt: lastActivityAt
            )
        }
    }

    /// The tasks `listTasks` answers with for one context, which is the transcript a reopened
    /// session reads.
    func willLoad(tasks: [A2ATask], for contextID: String) {
        lock.withLock { taskTranscripts[contextID] = tasks }
    }

    /// The contexts a listing answers with, which become the tasks they are grouped from.
    func willList(sessions: [A2AContextSummary]) {
        lock.withLock {
            listedTasks = ScriptedA2AFixtures.tasks(for: sessions)
            listTasksError = nil
        }
    }

    /// The tasks a listing that narrows to no context answers with.
    func willList(tasks: [A2ATask]) {
        lock.withLock { listedTasks = tasks }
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
        lock.withLock { transcriptError = error }
    }

    func willFailTranscript(with error: A2AError) {
        lock.withLock { transcriptError = error }
    }

    func willLoadAgain() {
        lock.withLock { transcriptError = nil }
    }

    func willLoadTranscriptAgain() {
        lock.withLock { transcriptError = nil }
    }

    func willFailCancel(with error: A2AError) {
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

    // MARK: - Listings

    /// Keeps the next task listing in flight until `releaseListTasks()` or its caller's
    /// cancellation, as a slow server is. One that ends by cancellation is counted in
    /// `recordedCancelledListTasks`.
    func willHoldListTasks() {
        lock.withLock { listTasksGate = ListTasksGate() }
    }

    func releaseListTasks() {
        let gate = lock.withLock {
            let held = listTasksGate ?? heldListTasksGate
            listTasksGate = nil
            heldListTasksGate = nil
            return held
        }
        Task { await gate?.release() }
    }

    /// Keeps the next transcript read in flight until `releaseTranscript()` or its caller's
    /// cancellation.
    func willHoldTranscript() {
        lock.withLock { transcriptGate = ListTasksGate() }
    }

    func releaseTranscript() {
        let gate = lock.withLock {
            let held = transcriptGate ?? heldTranscriptGate
            transcriptGate = nil
            heldTranscriptGate = nil
            return held
        }
        Task { await gate?.release() }
    }

    func willFailListTasks(with error: A2AError) {
        lock.withLock { listTasksError = error }
    }
}

extension A2AOpenChatsViewModel.AgentRepository {
    /// The open chats owner's handle on a scripted repository, which is told the agent it
    /// serves so a sent turn is recorded under it.
    @MainActor
    static func scripted(_ repository: ScriptedA2ARepository, agentID: String) -> Self {
        repository.willServe(agentID: agentID)
        return Self(agentID: agentID, repository: repository)
    }
}

/// Lets a test hold a task listing until it is released or its caller is cancelled.
actor ListTasksGate {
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

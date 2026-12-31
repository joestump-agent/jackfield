//
//  ScriptedA2ARepository.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// The `A2ARepository` double the agent chat tests script: the turn engine's, and the open
/// chats owner's. A test writes what each call answers before it drives the chat, in the
/// feature models the real client delivers. A turn is scripted either as the `A2ATurnEvent`s
/// the client maps a stream to, or as the `AgentTurnEvent`s the chat reads, which the double
/// turns into the artifact updates, status messages and metadata the client would have mapped
/// them from (`ScriptedA2ARepository+EventScripts`), so the engine runs the real bridge. One
/// stream left open keeps the turn running until the engine stops it or the test drops it.
///
/// Safety: every stored property is only read or written inside `lock.withLock`, from the test's
/// main actor and from the engine's tasks alike.
final class ScriptedA2ARepository: A2ARepository, @unchecked Sendable {
    // MARK: - Types

    struct SentTurn: Equatable {
        /// The A2A context the turn was sent under, which is the session it runs in.
        let contextID: String
        /// The agent the turn was sent to, which the test named with `willServe(agentID:)`.
        let agentID: String
        let text: String
        /// The A2A id the engine chose for the message, which is what a transcript that holds it
        /// is found by.
        let messageID: String
        /// The message's metadata, which carries the renderer's capabilities and, for an answer to
        /// a question, the structured answers.
        let metadata: [String: A2AJSONValue]
    }

    struct CancelledRun: Equatable {
        let taskID: String
    }

    /// An answer the chat sent to a question, read back from the message it was sent as.
    struct AnsweredQuestion: Equatable {
        let contextID: String
        /// The request the answer repeats, with the questions it asked left out: the wire carries
        /// the request's id and the answers only.
        let request: KagentQuestionRequest
        let answers: [KagentQuestionAnswer]
    }

    struct TurnScript {
        /// The events as the client delivers them.
        var events: [A2ATurnEvent] = []
        /// The events as the chat reads them, which the double maps before a stream yields them.
        var agentEvents: [AgentTurnEvent] = []
        var keepsStreamOpen = false
    }

    struct HeldStream {
        let continuation: AsyncStream<A2ATurnEvent>.Continuation
        let release: AsyncStream<Void>.Continuation
    }

    // MARK: - Properties

    let lock = NSLock()
    var calls: [String] = []
    /// The agent the repository serves, which a sent turn and an answer are recorded under.
    var agentID = ""
    var streamedTurns: [SentTurn] = []
    var cancelledRuns: [CancelledRun] = []
    var answeredQuestions: [AnsweredQuestion] = []
    var isStreamCancelled = false
    var heldStreams: [HeldStream] = []
    /// Streams a call returned that stay open but whose task has not registered them yet, and the
    /// failure of a drop that came in that gap. The chat says it is streaming before the task runs.
    var unregisteredStreams = 0
    var earlyDrop: A2AError?
    /// A release asked for in that same gap, which ends the stream once its task registers it.
    var earlyRelease = false
    /// The context the server puts a new chat's first message in, which its first frame names.
    var namedContext: String?
    var subscribedTaskIDs: [String] = []
    /// The `after` each activity check of a context's tasks asked for, in call order.
    var activityChecks: [Date] = []
    /// The tasks each `getTask` read asked for, in call order.
    var getTaskIDs: [String] = []
    var activityAnswers: [(newest: Date?, error: A2AError?)] = []
    var taskTranscripts: [String: [A2ATask]] = [:]
    var transcriptError: A2AError?
    var cancelError: A2AError?
    var cancelState = A2ATaskState.canceled
    var cancelGate: (stream: AsyncStream<Void>, release: AsyncStream<Void>.Continuation)?
    /// The release of a held cancel a call already took, which `releaseCancel()` ends.
    var takenCancelRelease: AsyncStream<Void>.Continuation?
    var nextTurn = TurnScript()
    var turnScripts: [TurnScript] = []
    var subscriptions: [TurnScript] = []
    var listedTasks: [A2ATask] = []
    var listTasksError: A2AError?
    /// Armed by a test, and taken by the next task listing, which `releaseListTasks()` then
    /// releases.
    var listTasksGate: ListTasksGate?
    var heldListTasksGate: ListTasksGate?
    /// The same for the next read of one context's transcript, which `releaseTranscript()` ends.
    var transcriptGate: ListTasksGate?
    var heldTranscriptGate: ListTasksGate?
    var cancelledListTasks = 0

    var recordedCalls: [String] { lock.withLock { calls } }
    var recordedTurns: [SentTurn] { lock.withLock { streamedTurns } }
    var recordedCancelledRuns: [CancelledRun] { lock.withLock { cancelledRuns } }
    var recordedAnswers: [AnsweredQuestion] { lock.withLock { answeredQuestions } }
    var isClientStreamCancelled: Bool { lock.withLock { isStreamCancelled } }
    /// The tasks `subscribeToTask` attached to, in call order.
    var recordedSubscribedTaskIDs: [String] { lock.withLock { subscribedTaskIDs } }
    /// The `after` the activity checks asked for, in call order.
    var recordedActivityChecks: [Date] { lock.withLock { activityChecks } }
    /// The tasks the silence watch's `getTask` reads asked for, in call order.
    var recordedGetTaskIDs: [String] { lock.withLock { getTaskIDs } }
    /// How many held task listings ended by their caller's cancellation.
    var recordedCancelledListTasks: Int { lock.withLock { cancelledListTasks } }

    // MARK: - Streams

    /// One scripted turn as the client's stream: the events in order, then held open or ended.
    /// - parameter contextID: The context the turn was asked for; empty for a new chat's first
    ///   message, whose context the server names.
    func a2aStream(for script: TurnScript, contextID: String) -> A2ATurnStream {
        let namedContext = lock.withLock { namedContext }
        var mapping = ScriptedTurnMapping(contextID: contextID, namedContext: namedContext)
        let events = mapping.events(for: script)
        let repository = self
        if script.keepsStreamOpen { lock.withLock { unregisteredStreams += 1 } }
        return A2ATurnStream(
            cancelStream: {
                repository.noteStreamCancelled()
                // The wire stream a cancel closes ends at once, which is what lets the turn end.
                repository.releaseHeldStream()
            },
            produce: { continuation in
            for event in events { continuation.yield(event) }
            guard script.keepsStreamOpen else { return }
            // The stream stays open until the test drops it, as a run that is still going does.
            let (gate, release) = AsyncStream<Void>.makeStream()
            repository.holdOpen(continuation: continuation, release: release)
            for await _ in gate {}
        })
    }

    func holdOpen(
        continuation: AsyncStream<A2ATurnEvent>.Continuation, release: AsyncStream<Void>.Continuation
    ) {
        let (drop, releaseNow) = lock.withLock { () -> (A2AError?, Bool) in
            let drop = takeEarlyDrop()
            // The release came before the task registered the stream: nothing was held to end,
            // so it would have stayed open for the rest of the test.
            if earlyRelease { earlyRelease = false; return (drop, true) }
            heldStreams.append(HeldStream(continuation: continuation, release: release))
            return (drop, false)
        }
        if releaseNow {
            continuation.finish()
            release.finish()
            return
        }
        if let drop { dropOpenStreams(failingWith: drop) }
    }

    /// Counts one stream as registered. Call it with the lock held.
    private func takeEarlyDrop() -> A2AError? {
        unregisteredStreams -= 1
        defer { if unregisteredStreams == 0 { earlyDrop = nil } }
        return earlyDrop
    }

    func noteStreamCancelled() {
        lock.withLock { isStreamCancelled = true }
    }

    /// Ends the stream held open most recently, as the wire stream a cancel closes does.
    func releaseHeldStream() {
        let held = lock.withLock { () -> HeldStream? in
            if let held = heldStreams.popLast() { return held }
            if unregisteredStreams > 0 { earlyRelease = true }
            return nil
        }
        guard let held else { return }
        held.continuation.finish()
        held.release.finish()
    }

    func record(_ call: String) {
        lock.withLock { calls.append(call) }
    }
}

//
//  ScriptedA2ARepository.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// One double that is both data accesses: the `A2ARepository` the turn engine runs over, and the
/// `KagentRepository` the owner of the open chats reconciles sessions with. Streams are built from
/// `A2ATurnEvent`s; one left open keeps the turn running until the engine stops it.
///
/// Safety: every stored property is only read or written inside `lock.withLock`, from the test's
/// main actor and from the engine's tasks alike.
final class ScriptedA2ARepository: A2ARepository, KagentRepository, @unchecked Sendable {
    // MARK: - Types

    struct SentTurn: Equatable {
        /// The A2A context the turn was sent under, which is the session it runs in.
        let contextID: String
        /// The agent the turn was sent to.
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
        let sessionID: String
        let agentID: String
        let taskID: String
    }

    struct AnsweredQuestion: Equatable {
        let sessionID: String
        let agentID: String
        let request: KagentQuestionRequest
        let answers: [KagentQuestionAnswer]
    }

    struct TurnScript {
        var events: [A2ATurnEvent] = []
        var keepsStreamOpen = false
    }

    struct HeldStream {
        let continuation: AsyncStream<A2ATurnEvent>.Continuation
        let release: AsyncStream<Void>.Continuation
    }

    // MARK: - Properties

    let lock = NSLock()
    var calls: [String] = []
    var streamedTurns: [SentTurn] = []
    var cancelledRuns: [CancelledRun] = []
    var answeredQuestions: [AnsweredQuestion] = []
    var createdNames: [String] = []
    var deletedSessionIDs: [String] = []
    var listedAgentIDs: [String?] = []
    var isStreamCancelled = false
    var heldStreams: [HeldStream] = []
    /// Streams a call returned that stay open but whose task has not registered them yet, and the
    /// failure of a drop that came in that gap. The chat says it is streaming before the task runs.
    var unregisteredStreams = 0
    var earlyDrop: A2AError?
    var heldAgentStreams: [(continuation: AsyncStream<AgentTurnEvent>.Continuation, release: AsyncStream<Void>.Continuation)] = []
    var subscribedTaskIDs: [String] = []
    var activityChecks: [Date] = []
    var activityAnswers: [(newest: Date?, error: A2AError?)] = []
    var taskTranscripts: [String: [A2ATask]] = [:]
    var entryTranscripts: [String: [AgentTranscriptEntry]] = [:]
    var transcriptActivity: [String: Date?] = [:]
    var transcriptError: AgentChatError?
    var cancelError: AgentChatError?
    var cancelState = A2ATaskState.canceled
    var cancelGate: (stream: AsyncStream<Void>, release: AsyncStream<Void>.Continuation)?
    /// The release of a held cancel a call already took, which `releaseCancel()` ends.
    var takenCancelRelease: AsyncStream<Void>.Continuation?
    var nextTurn = TurnScript()
    var turnScripts: [TurnScript] = []
    var subscriptions: [TurnScript] = []
    var listedTasks: [A2ATask] = []
    var sessionToCreate: A2AContextSummary?
    var createGate: AsyncStream<Void>?
    /// Armed by a test, and taken by the next `listSessions` call, which `releaseListSessions()`
    /// then releases.
    var listSessionsGate: ListSessionsGate?
    var heldListSessionsGate: ListSessionsGate?
    var cancelledListSessions = 0
    var sessions: [A2AContextSummary] = []
    var getSessionError: AgentChatError?
    var listSessionsError: AgentChatError?
    var deleteError: AgentChatError?
    var listedAgents: [A2AAgentSummary] = []
    var activeSessionsScript: [String: [A2AActiveContext]] = [:]
    var activeSessionsErrors: [String: AgentChatError] = [:]
    var activeSessionAgentIDs: [String] = []
    var inFlightActiveSessions = 0
    var peakConcurrentActiveSessions = 0
    var activeSessionsGate: ActiveSessionsGate?

    var recordedCalls: [String] { lock.withLock { calls } }
    var recordedTurns: [SentTurn] { lock.withLock { streamedTurns } }
    var recordedCancelledRuns: [CancelledRun] { lock.withLock { cancelledRuns } }
    var recordedAnswers: [AnsweredQuestion] { lock.withLock { answeredQuestions } }
    /// The names `createSession` was asked for, in call order.
    var recordedSessionNames: [String] { lock.withLock { createdNames } }
    /// The sessions `deleteSession` was asked to delete, in call order.
    var recordedDeletedSessionIDs: [String] { lock.withLock { deletedSessionIDs } }
    /// The `agentID` each `listSessions` call narrowed to, in call order; `nil` is every agent.
    var recordedListedAgentIDs: [String?] { lock.withLock { listedAgentIDs } }
    var isClientStreamCancelled: Bool { lock.withLock { isStreamCancelled } }
    /// The tasks `subscribeToTask` attached to, in call order.
    var recordedSubscribedTaskIDs: [String] { lock.withLock { subscribedTaskIDs } }
    /// The `after` the activity checks asked for, in call order.
    var recordedActivityChecks: [Date] { lock.withLock { activityChecks } }
    /// The agents `activeSessions` asked about, in call order.
    var recordedActiveSessionAgentIDs: [String] { lock.withLock { activeSessionAgentIDs } }
    /// The most `activeSessions` reads that ran at the same time.
    var recordedPeakConcurrentActiveSessions: Int { lock.withLock { peakConcurrentActiveSessions } }
    /// How many held `listSessions` calls ended by their caller's cancellation.
    var recordedCancelledListSessions: Int { lock.withLock { cancelledListSessions } }

    // MARK: - Streams

    /// The engine's stream of one scripted turn: the events in order, then held open or ended.
    func a2aStream(for script: TurnScript) -> A2ATurnStream {
        let repository = self
        if script.keepsStreamOpen { lock.withLock { unregisteredStreams += 1 } }
        return A2ATurnStream(
            cancelStream: {
                repository.noteStreamCancelled()
                // The wire stream a cancel closes ends at once, which is what lets the turn end.
                repository.releaseHeldStream()
            },
            produce: { continuation in
            for event in script.events { continuation.yield(event) }
            guard script.keepsStreamOpen else { return }
            // The stream stays open until the test drops it, as a run that is still going does.
            let (gate, release) = AsyncStream<Void>.makeStream()
            repository.holdOpen(continuation: continuation, release: release)
            for await _ in gate {}
        })
    }

    /// The owner's stream of one scripted turn, carried as the events the chat reads.
    func agentTurnStream(for script: TurnScript) -> AgentTurnStream {
        let repository = self
        if script.keepsStreamOpen { lock.withLock { unregisteredStreams += 1 } }
        return AgentTurnStream(cancel: { repository.noteStreamCancelled() }) { continuation in
            for event in script.events {
                if let result = KagentTurnFixtures.result(for: Self.agentTurnEvent(from: event)) {
                    continuation.yield(result)
                }
            }
            guard script.keepsStreamOpen else { return }
            // The stream stays open until the test drops it, as a run that is still going does.
            let (gate, release) = AsyncStream<Void>.makeStream()
            repository.holdAgentOpen(continuation: continuation, release: release)
            for await _ in gate {}
        }
    }

    func holdOpen(
        continuation: AsyncStream<A2ATurnEvent>.Continuation, release: AsyncStream<Void>.Continuation
    ) {
        let drop = lock.withLock {
            heldStreams.append(HeldStream(continuation: continuation, release: release))
            return takeEarlyDrop()
        }
        if let drop { dropOpenStreams(failingWith: drop) }
    }

    /// Counts one stream as registered. Call it with the lock held.
    private func takeEarlyDrop() -> A2AError? {
        unregisteredStreams -= 1
        defer { if unregisteredStreams == 0 { earlyDrop = nil } }
        return earlyDrop
    }

    func holdAgentOpen(
        continuation: AsyncStream<AgentTurnEvent>.Continuation, release: AsyncStream<Void>.Continuation
    ) {
        let drop = lock.withLock {
            heldAgentStreams.append((continuation: continuation, release: release))
            return takeEarlyDrop()
        }
        if let drop { dropOpenStreams(failingWith: drop) }
    }

    func noteStreamCancelled() {
        lock.withLock { isStreamCancelled = true }
    }

    /// Ends the stream held open most recently, as the wire stream a cancel closes does.
    func releaseHeldStream() {
        let held = lock.withLock { heldStreams.popLast() }
        guard let held else { return }
        held.continuation.finish()
        held.release.finish()
    }

    func record(_ call: String) {
        lock.withLock { calls.append(call) }
    }
}

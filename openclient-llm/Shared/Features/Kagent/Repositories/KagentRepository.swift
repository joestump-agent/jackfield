//
//  KagentRepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

// MARK: - KagentTurnStream

/// One A2A turn in progress.
///
/// `events` is the turn's `StreamResponse` sequence of
/// `lf.a2a.v1.A2AService/SendStreamingMessage`, or of `SubscribeToTask` for a turn the client
/// attached to again, mapped to `KagentTurnEvent` as the frames arrive. A stream that fails to
/// start, including a signed-out refusal, ends the sequence with `.failed`.
nonisolated struct KagentTurnStream: Sendable {
    let events: AsyncStream<KagentTurnEvent>

    private let cancelStream: @Sendable () -> Void
    /// Maps the raw responses until the events are consumed or this stream is cancelled.
    private let mappingTask: Task<Void, Never>

    /// - parameter responses: The raw `StreamResponse` results, in arrival order.
    init(
        responses: AsyncStream<StreamResult<Lf_A2a_V1_StreamResponse>>,
        cancel: @escaping @Sendable () -> Void
    ) {
        cancelStream = cancel
        let (stream, continuation) = AsyncStream<KagentTurnEvent>.makeStream()
        events = stream
        // Safety: `mapper` is created inside and never leaves this task, so it is the only
        // accessor of its mutable state. Nothing of the caller is captured.
        mappingTask = Task {
            var mapper = KagentTurnEventMapper.Turn()
            for await result in responses {
                for event in mapper.events(for: result) {
                    continuation.yield(event)
                }
            }
            // A stream can also simply end, without a completion result. A cancelled one ends
            // without a word more, but it does end: whoever is reading `events` must be let go.
            guard !Task.isCancelled else {
                continuation.finish()
                return
            }
            for event in mapper.streamEnded() {
                continuation.yield(event)
            }
            continuation.finish()
        }
        continuation.onTermination = { [mappingTask] _ in mappingTask.cancel() }
    }

    init(
        cancel: @escaping @Sendable () -> Void,
        produce: @escaping @Sendable (AsyncStream<KagentTurnEvent>.Continuation) async -> Void
    ) {
        cancelStream = cancel
        let (stream, continuation) = AsyncStream<KagentTurnEvent>.makeStream()
        events = stream
        mappingTask = Task {
            await produce(continuation)
            continuation.finish()
        }
        continuation.onTermination = { [mappingTask] _ in mappingTask.cancel() }
    }

    /// Closes the client stream. It does not cancel the agent's run on the server: that is
    /// `KagentRepository.cancelTurn(sessionID:agentID:taskID:)`.
    func cancel() {
        cancelStream()
        mappingTask.cancel()
    }
}

// MARK: - KagentRepository

/// kagent data access for UseCases and ViewModels.
///
/// Sessions live on the server, which stays the source of truth: this repository reads and writes
/// only the server. The local copy of an agent chat, its conversation and its binding, is written
/// by the chat and by the history reconcile, as `specs/kagent.instructions.md` describes.
nonisolated protocol KagentRepository: Sendable {
    /// The signed-in user. Throws when the token was refused.
    func currentUser() async throws -> KagentUser

    /// Every agent in a namespace, or in every namespace the signed-in user can reach.
    func listAgents(namespace: String?) async throws -> [KagentAgentSummary]

    /// One agent by its `namespace/name` identifier.
    func getAgent(id: String) async throws -> KagentAgentDetail

    /// Every session of the signed-in user, narrowed to one agent by its `namespace/name`.
    func listSessions(agentID: String?) async throws -> [KagentSessionSummary]

    func getSession(id: String) async throws -> KagentSessionSummary

    /// Deletes a session on the server, ending any turn still going in it rather than refusing
    /// while one is active: `kagent.api.v1.SessionService/DeleteSession` with `force`. A session
    /// that is already gone fails as not found.
    func deleteSession(id: String) async throws

    /// Creates a session with an agent. An empty `name` leaves it untitled.
    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary

    /// Sends one user message to a session and streams the agent's answer.
    /// - parameter messageID: The A2A id the message is sent under, chosen by the caller so that it
    ///   can recognise its own message in a transcript later. kagent accepts a message that opens a
    ///   task once per session, so that id names one turn however often it is sent.
    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> KagentTurnStream

    /// Answers the questions a parked turn waits on and streams what the agent does next. The
    /// answer goes to the task that asked, under kagent's human-in-the-loop extension.
    /// - parameter answers: One entry per question of the request, in its order.
    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream

    /// Attaches again to a turn whose run is still going on the server:
    /// `lf.a2a.v1.A2AService/SubscribeToTask`. The first frame is a snapshot of the task, so the
    /// events rebuild the reply so far before they continue it. A task that already ended is
    /// refused, and the sequence ends with `.failed`.
    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream

    /// Stops the agent's run for a turn on the server: `lf.a2a.v1.A2AService/CancelTask`.
    /// Closing the stream alone leaves the run going.
    /// - returns: The state the server left the task in. A run that had already finished answers
    ///   with the state it finished in, so `completed` means the stop came too late.
    @discardableResult
    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState

    /// The transcript of a session as the server stored it, oldest first, with the newest task
    /// status timestamp the server holds for the session, when it said one:
    /// `lf.a2a.v1.A2AService/ListTasks` for the session's context.
    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript

    /// The newest task status timestamp the session holds after `after`, or `nil` when nothing
    /// changed since: `lf.a2a.v1.A2AService/ListTasks` narrowed to `status_timestamp_after` and
    /// read without artifacts. This is the cheap check a chat that comes back makes, and the one
    /// its watch of a stream gone quiet makes while the chat is in the foreground.
    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date?

    /// The sessions of an agent that hold a task which has not finished: one that is running, or
    /// one that waits for the user. `lf.a2a.v1.A2AService/ListTasks` filtered by one status and by
    /// no context, which is what asks across every session of the agent; the filter takes one
    /// state, so this is a paged read per unfinished state, and no artifacts or history come back
    /// because only how the tasks stand is wanted.
    func activeSessions(agentID: String) async throws -> [KagentActiveSession]
}

// MARK: - Defaults

extension KagentRepository {
    /// Doubles written before agent chat need not implement these: they fail as unimplemented
    /// rather than pretending a turn stopped or a transcript was read.
    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        throw KagentError.unknown(code: .unimplemented)
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        throw KagentError.unknown(code: .unimplemented)
    }

    func deleteSession(id: String) async throws {
        throw KagentError.unknown(code: .unimplemented)
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        throw KagentError.unknown(code: .unimplemented)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? {
        throw KagentError.unknown(code: .unimplemented)
    }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] {
        throw KagentError.unknown(code: .unimplemented)
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        throw KagentError.unknown(code: .unimplemented)
    }
}

//
//  A2ARepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - A2ATurnStream

/// One turn in progress, however its events arrive: as a stream, or by polling a task that the
/// agent does not stream. `events` ends after `finished` or `failed`, or when the stream is
/// cancelled; a cancelled one ends without a word more, but it does end.
nonisolated final class A2ATurnStream: Sendable {
    let events: AsyncStream<A2ATurnEvent>

    /// Maps the turn's events until they are consumed or this stream is cancelled.
    private let producingTask: Task<Void, Never>
    private let cancelStream: @Sendable () -> Void

    /// Runs `produce` on a task of its own and ends `events` when it returns.
    /// - parameter cancelStream: Closes whatever `produce` reads. It does not stop the agent's
    ///   run on the server: that is `A2ARepository.cancelTask(id:)`.
    init(
        cancelStream: @escaping @Sendable () -> Void = {},
        produce: @escaping @Sendable (AsyncStream<A2ATurnEvent>.Continuation) async -> Void
    ) {
        self.cancelStream = cancelStream
        let (stream, continuation) = AsyncStream<A2ATurnEvent>.makeStream()
        events = stream
        producingTask = Task {
            await produce(continuation)
            continuation.finish()
        }
        continuation.onTermination = { [producingTask] _ in producingTask.cancel() }
    }

    /// Ends `events` and closes what feeds it.
    func cancel() {
        cancelStream()
        producingTask.cancel()
    }
}

// MARK: - A2ARepository

/// A2A data access for one agent, as its card says to reach it. Everything it answers is a
/// feature model; the binding's types stay under it.
nonisolated protocol A2ARepository: Sendable {
    /// `SendMessage`: starts or continues a task and answers a task or a direct message.
    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult

    /// `SendStreamingMessage`: one turn as a stream of events.
    /// - throws: `A2AError.unsupportedOperation` when the agent does not stream.
    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream

    /// One turn, streamed when the agent's card says it streams and polled otherwise: for such
    /// an agent, `SendMessage` and then `GetTask` until the task settles, because it refuses the
    /// two streaming operations (specification 3.3.4).
    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream

    /// `SubscribeToTask`: attaches again to a task that is still going. The first event is a
    /// snapshot of the task, so the events rebuild the reply so far before they continue it.
    /// - throws: `A2AError.unsupportedOperation` for a task that already ended, or when the
    ///   agent does not stream.
    func subscribeToTask(id: String) async throws -> A2ATurnStream

    /// `GetTask`: the task as it stands.
    /// - parameter historyLength: How many of the task's recent messages come back; `nil`
    ///   leaves it to the server.
    func getTask(id: String, historyLength: Int?) async throws -> A2ATask

    /// `ListTasks`: every task that matches the query, following every page.
    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask]

    /// `CancelTask`: asks the agent to stop the task.
    /// - returns: The task in the state the server left it. A run that had already finished
    ///   answers with the state it finished in, so `completed` means the stop came too late.
    /// - throws: `A2AError.taskNotCancelable` when the server refuses.
    @discardableResult
    func cancelTask(id: String) async throws -> A2ATask
}

//
//  A2AClientRepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The live `A2ARepository` over `A2AAPIClient`, for the one agent interface its endpoint names.
/// It follows every page, turns the binding's types into feature models, and keeps a turn's
/// events in one shape whether they arrive as a stream or by polling. The operations that turn an
/// answer into feature models leave the caller's actor for it, because a list of tasks is large.
nonisolated struct A2AClientRepository: A2ARepository {
    /// The most pages one `ListTasks` follows, so a server that repeats its token cannot keep
    /// the client reading.
    nonisolated static let maximumPages = 200

    /// How long a polled turn waits between two reads of its task.
    nonisolated static let pollInterval: Duration = .seconds(1)

    /// How long a polled turn may run before the client gives up on it. The task itself is left
    /// running on the server.
    nonisolated static let maximumPollingDuration: Duration = .seconds(15 * 60)

    /// Where the agent is reached, as chosen from its card.
    let endpoint: A2AAgentEndpoint

    private let apiClient: A2AAPIClient
    private let pause: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> Date

    /// - parameter endpoint: The interface to talk to; see `A2AAgentEndpoint.select(from:)`.
    /// - parameter apiClient: The client to talk with; one is built for the endpoint when absent.
    /// - parameter pause: How a polled turn waits. Tests inject their own.
    /// - parameter now: The clock a polled turn measures its time against. Tests inject their own.
    init(
        endpoint: A2AAgentEndpoint,
        apiClient: A2AAPIClient? = nil,
        pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.endpoint = endpoint
        self.apiClient = apiClient ?? A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant)
        self.pause = pause
        self.now = now
    }

    // MARK: - A2ARepository

    @concurrent
    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult {
        let result = try await apiClient.sendMessage(A2AWire.SendParameters(request, tenant: nil))
        if let task = result.task { return .task(A2ATask(wire: task)) }
        if let message = result.message { return .message(A2AMessage(wire: message)) }
        throw A2AError.invalidResponse
    }

    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        let stream = try await apiClient.sendStreamingMessage(A2AWire.SendParameters(request, tenant: nil))
        return Self.turnStream(from: stream)
    }

    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        // An agent that does not stream refuses both streaming operations, so its turns are
        // read by polling instead (specification 3.3.4).
        if endpoint.supportsStreaming {
            return try await streamMessage(request)
        }
        return try await pollTurn(request)
    }

    func subscribeToTask(id: String) async throws -> A2ATurnStream {
        let stream = try await apiClient.subscribeToTask(id: id)
        return Self.turnStream(from: stream)
    }

    @concurrent
    func getTask(id: String, historyLength: Int? = nil) async throws -> A2ATask {
        A2ATask(wire: try await apiClient.getTask(id: id, historyLength: historyLength))
    }

    @concurrent
    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        var tasks: [A2ATask] = []
        var pageToken = ""
        var pageCount = 0
        repeat {
            pageCount += 1
            guard pageCount <= Self.maximumPages else { throw A2AError.invalidResponse }
            let parameters = A2AWire.ListTasksParameters(query, tenant: nil, pageToken: pageToken)
            let page = try await apiClient.listTasks(parameters)
            tasks += (page.tasks ?? []).map(A2ATask.init(wire:))
            // The last page answers with an empty token. One that repeats itself is no progress.
            guard let next = page.nextPageToken, !next.isEmpty else { break }
            guard next != pageToken else { throw A2AError.invalidResponse }
            pageToken = next
        } while true
        return tasks
    }

    @concurrent
    @discardableResult
    func cancelTask(id: String) async throws -> A2ATask {
        A2ATask(wire: try await apiClient.cancelTask(id: id))
    }

    // MARK: - Streams

    /// Maps a stream of wire results to turn events until the turn ends or the stream is closed.
    private static func turnStream(from stream: A2AWireStream) -> A2ATurnStream {
        A2ATurnStream(cancelStream: stream.cancel) { continuation in
            var mapper = A2ATurnEventMapper.Turn()
            for await item in stream.events {
                switch item {
                case .failure(let error):
                    continuation.yield(.failed(error))
                    return
                case .result(let result):
                    for event in Self.events(for: result, mapper: &mapper) { continuation.yield(event) }
                }
                // A settled turn is over. The server closes the stream on a terminal state; on
                // a waiting one it may hold it open, so it is closed here.
                if mapper.isFinished {
                    stream.cancel()
                    return
                }
            }
            // A cancelled stream ends without a word more: the end-of-stream events belong to
            // a stream that ended on its own.
            guard !Task.isCancelled else { return }
            for event in mapper.streamEnded() { continuation.yield(event) }
        }
    }

    /// The turn events of one stream result, mapped from the binding's types as they arrive.
    private static func events(
        for result: A2AWire.StreamResult, mapper: inout A2ATurnEventMapper.Turn
    ) -> [A2ATurnEvent] {
        var events: [A2ATurnEvent] = []
        if let task = result.task {
            events += mapper.events(for: A2ATask(wire: task))
        }
        if let update = result.artifactUpdate {
            events += mapper.events(for: A2AArtifactUpdate(wire: update))
        }
        if let update = result.statusUpdate {
            events += mapper.statusEvents(
                A2ATaskStatus(wire: update.status), taskID: update.taskId, contextID: update.contextId ?? ""
            )
        }
        if let message = result.message {
            events += mapper.events(forMessage: A2AMessage(wire: message))
        }
        return events
    }

    // MARK: - Polling

    /// A turn for an agent that does not stream: `SendMessage`, then `GetTask` until the task is
    /// terminal or waits for the user. The send asks the agent to answer as soon as it has the
    /// task, so that a long one is not cut off by the unary timeout.
    private func pollTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        var request = request
        request.configuration.returnImmediately = true
        let (pause, now) = (self.pause, self.now)
        // The turn's clock starts before the send: a slow answer eats into the polling budget.
        let started = now()
        let first: A2ATask
        switch try await sendMessage(request) {
        case .task(let task): first = task
        case .message(let message):
            // A direct reply is whole as it is.
            return A2ATurnStream { continuation in
                continuation.yield(.message(message))
                continuation.yield(.finished(.completed))
            }
        }
        let taskID = first.id
        let apiClient = apiClient
        return A2ATurnStream { continuation in
            var mapper = A2ATurnEventMapper.Turn()
            var task = first
            while true {
                do {
                    try Task.checkCancellation()
                    for event in mapper.events(for: task) { continuation.yield(event) }
                    guard !task.status.state.isSettled else { return }
                    guard now().timeIntervalSince(started) < Self.pollingLimit else {
                        continuation.yield(.failed(.timedOut))
                        return
                    }
                    try await pause(Self.pollInterval)
                    task = A2ATask(wire: try await apiClient.getTask(id: taskID, historyLength: nil))
                } catch {
                    // A cancelled turn is control flow, not a failure.
                    if error is CancellationError || Task.isCancelled { return }
                    continuation.yield(.failed((error as? A2AError) ?? .invalidResponse))
                    return
                }
            }
        }
    }

    private static var pollingLimit: TimeInterval {
        Double(maximumPollingDuration.components.seconds)
    }
}

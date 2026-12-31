//
//  A2AAPIClient.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - A2AWireStreamItem

nonisolated enum A2AWireStreamItem: Equatable, Sendable {
    case result(A2AWire.StreamResult)
    case failure(A2AError)
}

// MARK: - A2AWireStream

nonisolated final class A2AWireStream: Sendable {
    let events: AsyncStream<A2AWireStreamItem>
    private let readingTask: Task<Void, Never>
    private let cancelImplementation: @Sendable () -> Void

    init(stream byteStream: A2AByteStream, requestID: String) {
        cancelImplementation = byteStream.cancel
        let (events, continuation) = AsyncStream<A2AWireStreamItem>.makeStream()
        self.events = events
        let readingTask = Task {
            var parser = A2ASSEParser()
            do {
                var buffer = Data()
                for try await byte in byteStream.bytes {
                    buffer.append(byte)
                    // Feeding on every line end keeps events arriving as they complete; the
                    // chunk bound keeps one parser pass bounded when a line runs long.
                    if byte == Self.lineFeed || byte == Self.carriageReturn || buffer.count >= Self.chunkSize {
                        Self.deliver(parser.feed(buffer), requestID: requestID, to: continuation)
                        buffer.removeAll(keepingCapacity: true)
                    }
                }
                Self.deliver(parser.feed(buffer), requestID: requestID, to: continuation)
                continuation.finish()
            } catch {
                if !Task.isCancelled {
                    let typed = (A2AError.transport(error) as? A2AError) ?? .transportFailure
                    continuation.yield(.failure(typed))
                }
                continuation.finish()
            }
        }
        self.readingTask = readingTask
        continuation.onTermination = { _ in readingTask.cancel() }
    }

    func cancel() {
        cancelImplementation()
        readingTask.cancel()
    }

    private static let chunkSize = 16_384
    private static let lineFeed: UInt8 = 0x0A
    private static let carriageReturn: UInt8 = 0x0D

    private static func deliver(
        _ events: [String], requestID: String, to continuation: AsyncStream<A2AWireStreamItem>.Continuation
    ) {
        for event in events {
            switch A2AAPIClient.decodeStreamEvent(event, requestID: requestID) {
            case .success(let item):
                continuation.yield(item)
            case .failure(let error):
                continuation.yield(.failure(error))
                continuation.finish()
                return
            }
        }
    }
}

// MARK: - A2AAPIClient

/// Every request builds its body, reads its answer, and decodes it off the caller's actor: the
/// chats that call are on the main actor, and a transcript can be tens of megabytes.
nonisolated struct A2AAPIClient: Sendable {
    nonisolated static let version = "1.0"
    nonisolated static let jsonContentType = "application/json"
    nonisolated static let eventStreamContentType = "text/event-stream"
    nonisolated static let requestTimeout: TimeInterval = 30
    nonisolated static let streamIdleTimeout: TimeInterval = 3_600
    nonisolated static let maximumResponseBytes = 32 * 1_024 * 1_024
    nonisolated static let maximumErrorBytes = 65_536

    let endpoint: URL
    let tenant: String

    private let transport: any A2ATransport

    init(endpoint: URL, tenant: String = "", transport: any A2ATransport = URLSessionA2ATransport()) {
        self.endpoint = endpoint
        self.tenant = tenant
        self.transport = transport
    }

    @concurrent
    func agentCard(at url: URL) async throws -> A2AAgentCard {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = Self.requestTimeout
        request.setValue(Self.jsonContentType, forHTTPHeaderField: "Accept")
        request.setValue(Self.version, forHTTPHeaderField: "A2A-Version")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch {
            throw A2AError.transport(error)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw A2AError.http(status: response.statusCode, isAgentCardRequest: true)
        }
        do {
            return try A2AAgentCard.decode(data)
        } catch {
            throw A2AError.invalidResponse
        }
    }

    func sendMessage(_ parameters: A2AWire.SendParameters) async throws -> A2AWire.SendResult {
        var parameters = parameters
        parameters.tenant = tenantField
        return try await call("SendMessage", parameters: parameters)
    }

    func getTask(id: String, historyLength: Int? = nil) async throws -> A2AWire.Task {
        try await call("GetTask", parameters: taskParameters(id: id, historyLength: historyLength))
    }

    func listTasks(_ parameters: A2AWire.ListTasksParameters) async throws -> A2AWire.ListTasksResult {
        var parameters = parameters
        parameters.tenant = tenantField
        return try await call("ListTasks", parameters: parameters)
    }

    func cancelTask(id: String) async throws -> A2AWire.Task {
        try await call("CancelTask", parameters: taskParameters(id: id, historyLength: nil))
    }

    func sendStreamingMessage(_ parameters: A2AWire.SendParameters) async throws -> A2AWireStream {
        var parameters = parameters
        parameters.tenant = tenantField
        return try await stream("SendStreamingMessage", parameters: parameters)
    }

    func subscribeToTask(id: String) async throws -> A2AWireStream {
        try await stream("SubscribeToTask", parameters: subscribeParameters(id: id))
    }

    private var tenantField: String? {
        tenant.isEmpty ? nil : tenant
    }

    private func taskParameters(id: String, historyLength: Int?) -> A2AWire.TaskParameters {
        A2AWire.TaskParameters(tenant: tenantField, id: id, historyLength: historyLength)
    }

    private func subscribeParameters(id: String) -> A2AWire.SubscribeParameters {
        A2AWire.SubscribeParameters(tenant: tenantField, id: id)
    }

    @concurrent
    private func call<Parameters: Encodable & Sendable, Result: Decodable & Sendable>(
        _ method: String,
        parameters: Parameters
    ) async throws -> Result {
        let id = UUID().uuidString
        let request = try makeRequest(
            body: A2AWire.Request(id: id, method: method, params: parameters),
            accept: Self.jsonContentType,
            timeout: Self.requestTimeout
        )
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch {
            throw A2AError.transport(error)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw failure(status: response.statusCode, body: data)
        }
        guard data.count <= Self.maximumResponseBytes else { throw A2AError.invalidResponse }
        return try Self.decodeResult(data, requestID: id)
    }

    @concurrent
    private func stream<Parameters: Encodable & Sendable>(
        _ method: String,
        parameters: Parameters
    ) async throws -> A2AWireStream {
        let id = UUID().uuidString
        let request = try makeRequest(
            body: A2AWire.Request(id: id, method: method, params: parameters),
            accept: Self.eventStreamContentType,
            timeout: Self.streamIdleTimeout
        )
        let stream: A2AByteStream
        let response: HTTPURLResponse
        do {
            (stream, response) = try await transport.bytes(for: request)
        } catch {
            throw A2AError.transport(error)
        }
        guard Self.isEventStream(response) else {
            // A body read that fails mid-way leaves the status mapping the failure; no raw
            // transport error escapes from reading the error body as one.
            let body = (try? await Self.errorBody(stream)) ?? Data()
            throw failure(status: response.statusCode, body: body)
        }
        return A2AWireStream(stream: stream, requestID: id)
    }

    private func makeRequest<Body: Encodable>(body: Body, accept: String, timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(Self.jsonContentType, forHTTPHeaderField: "Content-Type")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(Self.version, forHTTPHeaderField: "A2A-Version")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private func failure(status: Int, body: Data) -> A2AError {
        if let envelope = try? JSONDecoder().decode(A2AWire.Response<A2AJSONValue>.self, from: body),
           let failure = envelope.error {
            return failure.error
        }
        return (200..<300).contains(status) ? .invalidResponse : .http(status: status)
    }

    private static func errorBody(_ bytes: A2AByteStream) async throws -> Data {
        var data = Data()
        for try await byte in bytes.bytes {
            data.append(byte)
            if data.count >= maximumErrorBytes { break }
        }
        return data
    }

    private static func isEventStream(_ response: HTTPURLResponse) -> Bool {
        guard let contentType = response.value(forHTTPHeaderField: "Content-Type") else { return false }
        let value = contentType.lowercased().split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) }
        return value == eventStreamContentType
    }

    static func decodeResult<Result: Decodable & Sendable>(_ data: Data, requestID: String) throws -> Result {
        let envelope: A2AWire.Response<Result>
        do {
            envelope = try JSONDecoder().decode(A2AWire.Response<Result>.self, from: data)
        } catch {
            throw A2AError.invalidResponse
        }
        if let failure = envelope.error { throw failure.error }
        guard envelope.jsonrpc == "2.0", envelope.id == .string(requestID), let result = envelope.result else {
            throw A2AError.invalidResponse
        }
        return result
    }

    static func decodeStreamEvent(_ data: String, requestID: String) -> Result<A2AWireStreamItem, A2AError> {
        let bytes = Data(data.utf8)
        let decoded: A2AWire.StreamResult? = try? decodeResult(bytes, requestID: requestID)
        guard let result = decoded else {
            let failure = (try? JSONDecoder().decode(A2AWire.Response<A2AJSONValue>.self, from: bytes))?.error
            return .failure(failure?.error ?? .invalidResponse)
        }
        let isEmpty = result.task == nil && result.message == nil
            && result.statusUpdate == nil && result.artifactUpdate == nil
        return isEmpty ? .failure(.invalidResponse) : .success(.result(result))
    }
}

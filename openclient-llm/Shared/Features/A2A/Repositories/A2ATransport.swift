//
//  A2ATransport.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - A2AByteStream

/// One byte stream of a Server-Sent Events response, however the transport gives it.
nonisolated struct A2AByteStream: Sendable {
    let bytes: A2AByteSequence
    private let cancelImplementation: @Sendable () -> Void

    init(bytes: AsyncThrowingStream<UInt8, Error>, cancel: @escaping @Sendable () -> Void = {}) {
        self.bytes = A2AByteSequence(scripted: bytes)
        cancelImplementation = cancel
    }

    /// The bytes of a live response. The connection closes on `cancel()`, or once nothing holds the
    /// stream or reads it any more.
    init(bytes: URLSession.AsyncBytes) {
        self.bytes = A2AByteSequence(live: bytes)
        // Canceling the URL session task closes the connection at once instead of waiting for the
        // reader to notice its own cancellation.
        let sessionTask = bytes.task
        cancelImplementation = { sessionTask.cancel() }
    }

    /// Stops the stream at the transport level.
    func cancel() {
        cancelImplementation()
    }
}

// MARK: - A2AByteSequence

/// The bytes as they arrive. Those of a live response come straight out of the buffer `URLSession`
/// fills, with no task or queue in between, so reading suspends once a buffer and not once a byte.
nonisolated struct A2AByteSequence: AsyncSequence, Sendable {
    typealias Element = UInt8

    private var live: URLSession.AsyncBytes?
    private var scripted: AsyncThrowingStream<UInt8, Error>?
    private var connection: A2AByteStreamConnection?

    fileprivate init(live: URLSession.AsyncBytes) {
        self.live = live
        connection = A2AByteStreamConnection(task: live.task)
    }

    fileprivate init(scripted: AsyncThrowingStream<UInt8, Error>) {
        self.scripted = scripted
    }

    func makeAsyncIterator() -> Iterator {
        Iterator(
            live: live?.makeAsyncIterator(), scripted: scripted?.makeAsyncIterator(), connection: connection
        )
    }

    struct Iterator: AsyncIteratorProtocol {
        fileprivate var live: URLSession.AsyncBytes.AsyncIterator?
        fileprivate var scripted: AsyncThrowingStream<UInt8, Error>.AsyncIterator?
        fileprivate let connection: A2AByteStreamConnection?

        mutating func next(isolation actor: isolated (any Actor)?) async throws -> UInt8? {
            guard live == nil else { return try await live?.next(isolation: actor) }
            return try await scripted?.next(isolation: actor)
        }
    }
}

/// Closes a response's connection when its last reader is gone.
nonisolated private final class A2AByteStreamConnection: Sendable {
    private let task: URLSessionDataTask

    init(task: URLSessionDataTask) {
        self.task = task
    }

    deinit {
        task.cancel()
    }
}

// MARK: - A2ATransport

/// The HTTP transport the A2A API client depends on. Production uses URLSession by default; tests
/// inject a scripted transport instead of patching URL loading globally.
nonisolated protocol A2ATransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func bytes(for request: URLRequest) async throws -> (A2AByteStream, HTTPURLResponse)
}

// MARK: - URLSessionA2ATransport

/// The live transport over URLSession.
nonisolated struct URLSessionA2ATransport: A2ATransport {
    private let session: URLSession

    init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
    }

    // Requests carry the agent's credential in a header, so a redirect is followed only within the
    // origin it was sent to: a 3xx to another origin, or from https to http, comes back as the
    // redirect response itself instead of carrying the credential there.

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request, delegate: ServerRequestRedirectDelegate.shared)
        guard let http = response as? HTTPURLResponse else { throw A2AError.invalidResponse }
        return (data, http)
    }

    func bytes(for request: URLRequest) async throws -> (A2AByteStream, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request, delegate: ServerRequestRedirectDelegate.shared)
        guard let http = response as? HTTPURLResponse else { throw A2AError.invalidResponse }
        return (A2AByteStream(bytes: bytes), http)
    }
}

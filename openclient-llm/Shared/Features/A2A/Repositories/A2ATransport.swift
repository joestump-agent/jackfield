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
    let bytes: AsyncThrowingStream<UInt8, Error>
    private let cancelImplementation: @Sendable () -> Void

    init(bytes: AsyncThrowingStream<UInt8, Error>, cancel: @escaping @Sendable () -> Void = {}) {
        self.bytes = bytes
        cancelImplementation = cancel
    }

    /// Stops the stream at the transport level.
    func cancel() {
        cancelImplementation()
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
        let stream = AsyncThrowingStream<UInt8, Error> { continuation in
            let readingTask = Task {
                do {
                    for try await byte in bytes {
                        continuation.yield(byte)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in readingTask.cancel() }
        }
        // Closing the stream cancels the URL session task, so the connection closes at once
        // instead of waiting for the byte reader to notice the cancellation.
        let sessionTask = bytes.task
        return (A2AByteStream(bytes: stream, cancel: { sessionTask.cancel() }), http)
    }
}

//
//  PendingKagentHTTPClient.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
@testable import openclient_llm

// Safety: `requests` and `pendingResponses` are only read or written while holding `lock`.
/// `HTTPClientInterface` double that holds every unary request open until the client cancels
/// it, then answers `.canceled` the way `KagentHTTPClient` does when URLSession cancels a task.
/// Use it to exercise cancellation and the client-side timeout. Streams are never expected.
nonisolated final class PendingKagentHTTPClient: HTTPClientInterface, @unchecked Sendable {
    // MARK: - Properties

    private let lock = NSLock()
    private var requests: [HTTPRequest<Data?>] = []
    private var pendingResponses: [@Sendable (HTTPResponse) -> Void] = []
    private let requestSignal: AsyncStream<Void>
    private let signalContinuation: AsyncStream<Void>.Continuation

    var recordedRequests: [HTTPRequest<Data?>] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    // MARK: - Init

    init() {
        (requestSignal, signalContinuation) = AsyncStream.makeStream()
    }

    // MARK: - Public

    /// Returns once a request has arrived, whether or not it is still open.
    func waitForRequest() async {
        for await _ in requestSignal {
            return
        }
    }

    /// Answers every open request as cancelled.
    func cancelAll() {
        lock.lock()
        let responses = pendingResponses
        pendingResponses.removeAll()
        lock.unlock()
        responses.forEach { $0(Self.canceledResponse()) }
    }

    func unary(
        request: HTTPRequest<Data?>,
        onMetrics: @escaping @Sendable (HTTPMetrics) -> Void,
        onResponse: @escaping @Sendable (HTTPResponse) -> Void
    ) -> Cancelable {
        lock.lock()
        requests.append(request)
        pendingResponses.append(onResponse)
        lock.unlock()
        signalContinuation.yield()
        return Cancelable { [self] in cancelAll() }
    }

    func stream(
        request: HTTPRequest<Data?>,
        responseCallbacks: ResponseCallbacks
    ) -> RequestCallbacks<Data> {
        RequestCallbacks(cancel: {}, sendData: { _ in }, sendClose: {})
    }

    // MARK: - Responses

    static func canceledResponse() -> HTTPResponse {
        HTTPResponse(
            code: .canceled,
            headers: [:],
            message: nil,
            trailers: [:],
            error: ConnectError.canceled(),
            tracingInfo: nil
        )
    }
}

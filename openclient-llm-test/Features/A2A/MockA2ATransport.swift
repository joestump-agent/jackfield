//
//  MockA2ATransport.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// A scripted transport for A2A tests. It records every request and answers it from queued
/// replies, so the real API client path is exercised without global URL loading hooks.
///
/// Safety: every stored property lives in `state`, which is read and written under `lock` only.
/// Tests and the client call into it from different tasks, so the lock is what makes those
/// accesses safe.
nonisolated final class MockA2ATransport: A2ATransport, @unchecked Sendable {
    let baseURL: URL

    struct Request: Sendable {
        let urlRequest: URLRequest

        var httpMethod: String { urlRequest.httpMethod ?? "" }
        var url: URL { urlRequest.url ?? URL(string: "https://invalid.test")! }
        var headers: [String: String] { urlRequest.allHTTPHeaderFields ?? [:] }
        var body: Data { urlRequest.httpBody ?? Data() }
        var envelope: A2ATestEnvelope? { try? JSONDecoder().decode(A2ATestEnvelope.self, from: body) }

        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    enum Reply: Sendable {
        case json(status: Int = 200, contentType: String = "application/json", body: String)
        case stream(events: [String], lineEnding: String = "\n")
        case openStream(events: [String])
        case stall
        case failure(URLError)
        /// A body that ends the connection mid-read: the bytes arrive, then the error.
        case jsonThrowing(status: Int = 200, contentType: String = "application/json", body: String, error: URLError)
    }

    private final class State {
        var requests: [Request] = []
        var replies: [String: [Reply]] = [:]
        var standingReplies: [String: Reply] = [:]
        var deliveryClosures: [String: [@Sendable () -> Void]] = [:]
        var deliveryExpectations: [String: [XCTestExpectation]] = [:]
        var deliveredCounts: [String: Int] = [:]
        var cancelledStreams = 0
        let lock = NSLock()
    }

    private let state = State()

    init(baseURL: URL = URL(string: "https://a2a.test")!) {
        self.baseURL = baseURL
    }

    // MARK: Scripting

    func respond(to method: String, with reply: Reply) {
        withLock { $0.replies[method, default: []].append(reply) }
    }

    /// Answers every request for the method that one host gets, once no queued reply is left. For a reader that is
    /// cancelled and starts over, which takes a reply each time.
    func alwaysRespond(to method: String, host: String, with reply: Reply) {
        withLock { $0.standingReplies["\(method) \(host)"] = reply }
    }

    func requests(for method: String) -> [Request] {
        requests.filter { $0.envelope?.method == method }
    }

    func requests(forPath path: String) -> [Request] {
        requests.filter { $0.httpMethod == "GET" && $0.url.path == path }
    }

    var requests: [Request] {
        withLock { $0.requests }
    }

    var cancelledStreamCount: Int {
        withLock { $0.cancelledStreams }
    }

    func onDelivery(of method: String, perform closure: @escaping @Sendable () -> Void) {
        withLock { $0.deliveryClosures[method, default: []].append(closure) }
    }

    func expectationForDelivery(to method: String) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "\(method) delivered")
        let alreadyDelivered = withLock { state -> Bool in
            let delivered = (state.deliveredCounts[method] ?? 0) > 0
            if !delivered {
                state.deliveryExpectations[method, default: []].append(expectation)
            }
            return delivered
        }
        if alreadyDelivered {
            expectation.fulfill()
        }
        return expectation
    }

    // MARK: - A2ATransport

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let recorded = Request(urlRequest: request)
        let reply = takeReply(for: recorded)
        switch reply {
        case .failure(let error): throw error
        case .stall:
            noteDelivered(recorded.envelope?.method ?? recorded.httpMethod)
            try await Task.sleep(nanoseconds: 3_600_000_000_000)
            throw CancellationError()
        case .stream(let events, let ending):
            let body = sseBody(events: events, lineEnding: ending)
            return response(
                for: request, status: 200, contentType: "text/event-stream", body: body,
                key: recorded.envelope?.method
            )
        case .openStream(let events):
            let body = sseBody(events: events, lineEnding: "\n")
            return response(
                for: request, status: 200, contentType: "text/event-stream", body: body,
                key: recorded.envelope?.method
            )
        case .json(let status, let contentType, let body):
            return response(
                for: request, status: status, contentType: contentType, body: body,
                key: recorded.envelope?.method ?? recorded.httpMethod
            )
        case .jsonThrowing(let status, let contentType, let body, _):
            return response(
                for: request, status: status, contentType: contentType, body: body,
                key: recorded.envelope?.method ?? recorded.httpMethod
            )
        }
    }

    func bytes(for request: URLRequest) async throws -> (A2AByteStream, HTTPURLResponse) {
        let recorded = Request(urlRequest: request)
        let reply = takeReply(for: recorded)
        switch reply {
        case .failure(let error): throw error
        case .stall:
            let response = try httpResponse(for: request, status: 200, contentType: "text/event-stream")
            let stream = AsyncThrowingStream<UInt8, Error> { _ in }
            noteDelivered(recorded.envelope?.method ?? recorded.httpMethod)
            return (A2AByteStream(bytes: stream) { [self] in noteStreamCancelled() }, response)
        case .json(let status, let contentType, let body):
            let response = try httpResponse(for: request, status: status, contentType: contentType)
            let payload = bodyBytes(body, requestID: recorded.envelope?.id ?? "")
            noteDelivered(recorded.envelope?.method ?? recorded.httpMethod)
            return (A2AByteStream(bytes: byteStream(payload: payload)), response)
        case .jsonThrowing(let status, let contentType, let body, let error):
            let response = try httpResponse(for: request, status: status, contentType: contentType)
            let payload = bodyBytes(body, requestID: recorded.envelope?.id ?? "")
            noteDelivered(recorded.envelope?.method ?? recorded.httpMethod)
            return (A2AByteStream(bytes: byteStream(payload: payload, endingWith: error)), response)
        case .stream(let events, let ending):
            let response = try httpResponse(for: request, status: 200, contentType: "text/event-stream")
            let payload = bodyBytes(sseBody(events: events, lineEnding: ending), requestID: recorded.envelope?.id ?? "")
            noteDelivered(recorded.envelope?.method ?? recorded.httpMethod)
            return (A2AByteStream(bytes: byteStream(payload: payload)), response)
        case .openStream(let events):
            let response = try httpResponse(for: request, status: 200, contentType: "text/event-stream")
            let payload = bodyBytes(sseBody(events: events, lineEnding: "\n"), requestID: recorded.envelope?.id ?? "")
            let holder = ByteStreamHolder()
            let stream = AsyncThrowingStream<UInt8, Error> { continuation in
                holder.continuation = continuation
                for byte in payload { continuation.yield(byte) }
                // The connection stays open until the caller cancels it, as a live SSE
                // response does.
            }
            noteDelivered(recorded.envelope?.method ?? recorded.httpMethod)
            let bytes = A2AByteStream(bytes: stream) { [self, holder] in
                noteStreamCancelled()
                holder.finish()
            }
            return (bytes, response)
        }
    }

    // MARK: Private

    /// A byte stream that yields the payload, as a response body arrives.
    private func byteStream(payload: Data, endingWith error: URLError? = nil) -> AsyncThrowingStream<UInt8, Error> {
        AsyncThrowingStream<UInt8, Error> { continuation in
            for byte in payload { continuation.yield(byte) }
            if let error { continuation.finish(throwing: error) } else { continuation.finish() }
        }
    }

    /// Holds a byte stream's continuation, so the stream's cancel closure can close it later.
    private final class ByteStreamHolder: @unchecked Sendable {
        var continuation: AsyncThrowingStream<UInt8, Error>.Continuation?

        func finish() {
            continuation?.finish()
            continuation = nil
        }
    }

    private func sseBody(events: [String], lineEnding: String) -> String {
        events.map { event in
            let lines = event.split(separator: "\n", omittingEmptySubsequences: false)
            let fields = lines.map { "data: \($0)\(lineEnding)" }.joined()
            return "\(fields)\(lineEnding)"
        }.joined()
    }

    private func takeReply(for request: Request) -> Reply {
        withLock { state in
            state.requests.append(request)
            let key = request.envelope?.method ?? request.httpMethod
            var replies = state.replies[key] ?? []
            let reply = replies.isEmpty
                ? state.standingReplies["\(key) \(request.url.host() ?? "")"]
                : replies.removeFirst()
            state.replies[key] = replies
            return reply ?? .json(status: 404, body: "")
        }
    }

    private func response(
        for request: URLRequest, status: Int, contentType: String, body: String, key: String?
    ) -> (Data, HTTPURLResponse) {
        let requestID = (try? JSONDecoder().decode(A2ATestEnvelope.self, from: request.httpBody ?? Data()))?.id ?? ""
        let data = bodyBytes(body, requestID: requestID)
        noteDelivered(key)
        let response = try? httpResponse(for: request, status: status, contentType: contentType)
        guard let response else { preconditionFailure("A recorded request always has a URL") }
        return (data, response)
    }

    private func bodyBytes(_ body: String, requestID: String) -> Data {
        let text = body.replacingOccurrences(of: A2AFixtures.idPlaceholder, with: requestID)
        return Data(text.utf8)
    }

    private func httpResponse(for request: URLRequest, status: Int, contentType: String) throws -> HTTPURLResponse {
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": contentType]
              ) else {
            throw URLError(.badServerResponse)
        }
        return response
    }

    private func noteDelivered(_ key: String?) {
        let (closures, expectations) = withLock { state -> ([@Sendable () -> Void], [XCTestExpectation]) in
            var closures: [@Sendable () -> Void] = []
            var expectations: [XCTestExpectation] = []
            if let key {
                closures = state.deliveryClosures[key] ?? []
                state.deliveryClosures[key] = []
                expectations = state.deliveryExpectations.removeValue(forKey: key) ?? []
                state.deliveredCounts[key, default: 0] += 1
            }
            return (closures, expectations)
        }
        closures.forEach { $0() }
        expectations.forEach { $0.fulfill() }
    }

    private func noteStreamCancelled() {
        withLock { $0.cancelledStreams += 1 }
    }

    private func withLock<T>(_ body: (State) -> T) -> T {
        state.lock.lock()
        defer { state.lock.unlock() }
        return body(state)
    }
}

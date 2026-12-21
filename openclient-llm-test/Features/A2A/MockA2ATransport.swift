//
//  MockA2ATransport.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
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
    }

    private final class State {
        var requests: [Request] = []
        var replies: [String: [Reply]] = [:]
        var streamDeliveries: [String: AsyncThrowingStream<UInt8, Error>.Continuation] = [:]
        var deliveryClosures: [String: [@Sendable () -> Void]] = [:]
        var deliveryExpectations: [String: [XCTestExpectation]] = [:]
        var deliveredKeys: Set<String> = []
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
        let wasDelivered = withLock { state -> Bool in
            if state.deliveredKeys.contains(method) {
                return true
            }
            state.deliveryExpectations[method, default: []].append(expectation)
            return false
        }
        if wasDelivered {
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
            return response(for: request, status: 200, contentType: "text/event-stream", body: body, key: recorded.envelope?.method)
        case .openStream(let events):
            let body = sseBody(events: events, lineEnding: "\n")
            return response(for: request, status: 200, contentType: "text/event-stream", body: body, key: recorded.envelope?.method)
        case .json(let status, let contentType, let body):
            return response(for: request, status: status, contentType: contentType, body: body, key: recorded.envelope?.method ?? recorded.httpMethod)
        }
    }

    func bytes(for request: URLRequest) async throws -> (A2AByteStream, HTTPURLResponse) {
        let recorded = Request(urlRequest: request)
        let reply = takeReply(for: recorded)
        switch reply {
        case .failure(let error): throw error
        case .stall:
            let response = try httpResponse(for: request, status: 200, contentType: "text/event-stream")
            let key = recorded.envelope?.method ?? recorded.httpMethod
            let stream = AsyncThrowingStream<UInt8, Error> { continuation in
                withLock { $0.streamDeliveries[key] = continuation }
                noteDelivered(key)
            }
            let bytes = A2AByteStream(bytes: stream) { [self] in
                finishStreamDelivery(for: key)
                noteStreamCancelled()
            }
            return (bytes, response)
        case .json(let status, let contentType, let body):
            let response = try httpResponse(for: request, status: status, contentType: contentType)
            let payload = bodyBytes(body, requestID: recorded.envelope?.id ?? "")
            let stream = AsyncThrowingStream<UInt8, Error> { continuation in
                for byte in payload { continuation.yield(byte) }
                continuation.finish()
            }
            noteDelivered(recorded.envelope?.method ?? recorded.httpMethod)
            return (A2AByteStream(bytes: stream), response)
        case .stream(let events, let ending):
            let response = try httpResponse(for: request, status: 200, contentType: "text/event-stream")
            let body = sseBody(events: events, lineEnding: ending)
            let payload = bodyBytes(body, requestID: recorded.envelope?.id ?? "")
            let stream = AsyncThrowingStream<UInt8, Error> { continuation in
                for byte in payload { continuation.yield(byte) }
                continuation.finish()
            }
            noteDelivered(recorded.envelope?.method ?? recorded.httpMethod)
            return (A2AByteStream(bytes: stream), response)
        case .openStream(let events):
            let response = try httpResponse(for: request, status: 200, contentType: "text/event-stream")
            let body = sseBody(events: events, lineEnding: "\n")
            let payload = bodyBytes(body, requestID: recorded.envelope?.id ?? "")
            let key = recorded.envelope?.method ?? recorded.httpMethod
            let stream = AsyncThrowingStream<UInt8, Error> { continuation in
                Task {
                    for byte in payload {
                        continuation.yield(byte)
                    }
                    withLock { $0.streamDeliveries[key] = continuation }
                    noteDelivered(key)
                }
            }
            let bytes = A2AByteStream(bytes: stream) { [self] in
                finishStreamDelivery(for: key)
                noteStreamCancelled()
            }
            return (bytes, response)
        }
    }

    // MARK: Private

    private func takeReply(for request: Request) -> Reply {
        withLock { state in
            state.requests.append(request)
            let key = request.envelope?.method ?? request.httpMethod
            var replies = state.replies[key] ?? []
            let reply = replies.isEmpty ? nil : replies.removeFirst()
            if replies.isEmpty {
                state.replies.removeValue(forKey: key)
            } else {
                state.replies[key] = replies
            }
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

    private func sseBody(events: [String], lineEnding: String) -> String {
        events.map { event in
            let lines = event.split(separator: "\n", omittingEmptySubsequences: false)
            let fields = lines.map { "data: \($0)\(lineEnding)" }.joined()
            return "\(fields)\(lineEnding)"
        }.joined()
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
            guard let key else { return ([], []) }
            state.deliveredKeys.insert(key)
            let closures = state.deliveryClosures[key] ?? []
            state.deliveryClosures[key] = []
            let expectations = state.deliveryExpectations[key] ?? []
            state.deliveryExpectations[key] = []
            return (closures, expectations)
        }
        closures.forEach { $0() }
        expectations.forEach { $0.fulfill() }
    }

    private func finishStreamDelivery(for key: String) {
        let continuation = withLock { state -> AsyncThrowingStream<UInt8, Error>.Continuation? in
            let continuation = state.streamDeliveries[key]
            state.streamDeliveries.removeValue(forKey: key)
            return continuation
        }
        continuation?.finish()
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

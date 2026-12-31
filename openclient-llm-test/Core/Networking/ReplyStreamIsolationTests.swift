//
//  ReplyStreamIsolationTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/31/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Synchronization
import XCTest
@testable import openclient_llm

/// A reply that streams in must not need the main thread: these tests block it once the request is out
/// and expect the reading, the event parsing, and the decoding to reach the end of the reply all the same.
@MainActor
final class ReplyStreamIsolationTests: XCTestCase {
    private var session: URLSession!

    override func setUp() async throws {
        try await super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatedReplyURLProtocol.self]
        session = URLSession(configuration: configuration)
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        session = nil
        try await super.tearDown()
    }

    func test_streamAgentCompletion_mainThreadBlocked_stillReachesTheCompletedReply() async throws {
        // Given
        let log = ReplyLog()
        let events = makeRepository().streamAgentCompletion(
            messages: [], model: "test", parameters: .default, tools: nil
        )
        let consumer = Task.detached {
            for try await event in events {
                switch event {
                case .token(let text): log.append(text)
                case .completed(let response): log.append("completed \(response.id)")
                case .reasoning, .toolCallsDetected: log.append("unexpected")
                }
            }
            log.finish()
        }

        // When
        await log.waitForFirstEntry()
        GatedReplyURLProtocol.releaseRest()

        // Then
        XCTAssertTrue(log.finishesWhileBlockingThisThread())
        XCTAssertEqual(log.entries, ["Hello", " there", "completed reply"])
        try await consumer.value
    }

    func test_streamMessage_mainThreadBlocked_stillDecodesTextAndImage() async throws {
        // Given
        let log = ReplyLog()
        let chunks = makeRepository().streamMessage(messages: [], model: "test", parameters: .default)
        let consumer = Task.detached {
            for try await chunk in chunks {
                switch chunk {
                case .token(let text): log.append(text)
                case .image(let data): log.append("image \(data.count)")
                case .reasoning, .usage, .generatedFiles: log.append("unexpected")
                }
            }
            log.finish()
        }

        // When
        await log.waitForFirstEntry()
        GatedReplyURLProtocol.releaseRest()

        // Then
        XCTAssertTrue(log.finishesWhileBlockingThisThread())
        XCTAssertEqual(log.entries, ["Hello", " there", "image 42"])
        try await consumer.value
    }

    private func makeRepository() -> ChatRepository {
        ChatRepository(
            apiClient: APIClient(session: session, serverBaseURL: "https://example.invalid", apiKey: ""),
            attachmentRepository: MockAttachmentRepository()
        )
    }
}

// MARK: - Test doubles

/// What the consumer of a reply saw, written from a background task and read by the test.
nonisolated private final class ReplyLog: Sendable {
    private let state = Mutex<[String]>([])
    private let first = AsyncStream<Void>.makeStream()
    private let finished = DispatchSemaphore(value: 0)

    var entries: [String] { state.withLock { $0 } }

    func append(_ entry: String) {
        state.withLock { $0.append(entry) }
        first.continuation.yield()
    }

    func finish() {
        first.continuation.finish()
        finished.signal()
    }

    func waitForFirstEntry() async {
        for await _ in first.stream { return }
    }

    /// Blocks the calling thread until the reply ends. False when it did not end in time.
    func finishesWhileBlockingThisThread() -> Bool {
        finished.wait(timeout: .now() + 5) == .success
    }
}

/// Answers with the first event of a reply and sends the rest once a test lets it.
nonisolated private final class GatedReplyURLProtocol: URLProtocol {
    private static let gate = DispatchSemaphore(value: 0)

    static func releaseRest() {
        gate.signal()
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.firstEvent.utf8))
        // Safety: only this block uses the protocol from here on, and the test waits for its last event.
        nonisolated(unsafe) let reply = self
        DispatchQueue.global().async {
            guard Self.gate.wait(timeout: .now() + 10) == .success else {
                reply.client?.urlProtocol(reply, didFailWithError: URLError(.timedOut))
                return
            }
            reply.client?.urlProtocol(reply, didLoad: Data(Self.rest.utf8))
            reply.client?.urlProtocolDidFinishLoading(reply)
        }
    }

    override func stopLoading() {}

    private static let firstEvent = event(#"{"content":"Hello"}"#)
    private static let image = "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
    private static let rest = event(#"{"content":" there"}"#)
        + event(#"{"images":[{"image_url":{"url":"data:image/gif;base64,\#(image)"}}]}"#, finish: "\"stop\"")
        + "data: [DONE]\n\n"

    private static func event(_ delta: String, finish: String = "null") -> String {
        "data: {\"id\":\"reply\",\"choices\":[{\"index\":0,\"delta\":\(delta),\"finish_reason\":\(finish)}]}\n\n"
    }
}

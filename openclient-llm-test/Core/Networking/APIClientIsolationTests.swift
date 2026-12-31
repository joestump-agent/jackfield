//
//  APIClientIsolationTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/31/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Synchronization
import XCTest
@testable import openclient_llm

/// The app's code runs on the main actor unless it says otherwise, so these tests look at the thread
/// the work runs on instead of trusting an annotation.
@MainActor
final class APIClientIsolationTests: XCTestCase {
    func test_requests_encodeTheBodyOffTheMainThread() async throws {
        // Given
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockMultipartURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let sut = APIClient(session: session, serverBaseURL: "https://example.invalid", apiKey: "")
        let body = ThreadProbeBody()

        // When
        let _: MockMultipartURLProtocol.CapturedRequest = try await sut.request(
            endpoint: "chat/completions", method: .post, body: body
        )
        _ = try await sut.rawDataRequest(endpoint: "v1/audio/speech", body: body)
        for try await _ in sut.streamRequest(endpoint: "chat/completions", body: body) {}

        // Then
        XCTAssertEqual(body.encodedOnMainThread, [false, false, false])
    }

    func test_completeReplies_decodeOffTheMainThread() async throws {
        // Given
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockMultipartURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let sut = APIClient(session: session, serverBaseURL: "https://example.invalid", apiKey: "")

        // When
        let plain: ThreadProbeReply = try await sut.request(endpoint: "models", method: .get, body: nil)
        let query: ThreadProbeReply = try await sut.request(
            endpoint: "mcp-rest/tools/list", method: .get, body: nil, queryItems: []
        )
        let multipart: ThreadProbeReply = try await sut.multipartRequest(
            endpoint: "images/edits", fields: [:], files: [], queryItems: nil, timeoutInterval: 60
        )

        // Then
        XCTAssertEqual([plain, query, multipart].map(\.decodedOnMainThread), [false, false, false])
    }
}

/// Remembers the kind of thread it was decoded on. The reply's content does not matter.
nonisolated private struct ThreadProbeReply: Decodable, Sendable {
    let decodedOnMainThread: Bool

    init(from decoder: Decoder) {
        decodedOnMainThread = Thread.isMainThread
    }
}

/// Records the kind of thread each encoding ran on.
nonisolated private final class ThreadProbeBody: Encodable, Sendable {
    private enum CodingKeys: CodingKey { case model }

    private let threads = Mutex<[Bool]>([])

    var encodedOnMainThread: [Bool] { threads.withLock { $0 } }

    func encode(to encoder: Encoder) throws {
        threads.withLock { $0.append(Thread.isMainThread) }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("test", forKey: .model)
    }
}

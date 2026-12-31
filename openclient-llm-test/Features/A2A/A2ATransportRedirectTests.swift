//
//  A2ATransportRedirectTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Exercises the live URLSession transport against a URL protocol fixture: an A2A request carries
/// the agent's credential in a header, so a redirect may take it only within the same origin, and
/// closing a stream must close its connection.
@MainActor
final class A2ATransportRedirectTests: XCTestCase {
    private var session: URLSession!
    private var transport: URLSessionA2ATransport!

    override func setUp() async throws {
        try await super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [A2ARedirectFixtureURLProtocol.self]
        session = URLSession(configuration: configuration)
        transport = URLSessionA2ATransport(session: session)
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        session = nil
        transport = nil
        A2ARedirectFixtureURLProtocol.stopped = nil
        try await super.tearDown()
    }

    func test_data_crossOriginRedirect_isNotFollowed() async throws {
        // When
        let (_, response) = try await transport.data(for: Self.request(route: "cross"))

        // Then: the redirect comes back as it is; the credential never reached the other origin.
        XCTAssertEqual(response.statusCode, 307)
    }

    func test_data_httpsToHTTPRedirect_isNotFollowed() async throws {
        // When
        let (_, response) = try await transport.data(for: Self.request(route: "downgrade"))

        // Then
        XCTAssertEqual(response.statusCode, 307)
    }

    func test_data_sameOriginRedirect_isFollowedWithItsCredential() async throws {
        // When
        let (data, response) = try await transport.data(for: Self.request(route: "same"))

        // Then
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(String(bytes: data, encoding: .utf8), "secret")
    }

    func test_bytes_crossOriginRedirect_isNotFollowed() async throws {
        // When
        let (_, response) = try await transport.bytes(for: Self.request(route: "cross"))

        // Then
        XCTAssertEqual(response.statusCode, 307)
    }

    func test_bytes_cancel_closesTheConnection() async throws {
        // Given: a stream that sends its headers and then stays open.
        let stopped = expectation(description: "The connection closed")
        A2ARedirectFixtureURLProtocol.stopped = stopped
        let (stream, response) = try await transport.bytes(for: Self.request(route: "open"))
        XCTAssertEqual(response.statusCode, 200)

        // When
        stream.cancel()

        // Then
        await fulfillment(of: [stopped], timeout: 5)
    }

    func test_bytes_droppedUnread_closesTheConnection() async throws {
        // Given: a stream that stays open.
        let stopped = expectation(description: "The connection closed")
        A2ARedirectFixtureURLProtocol.stopped = stopped

        // When: the only reference goes away without a cancel, as after a refused stream's error body.
        do {
            let (stream, _) = try await transport.bytes(for: Self.request(route: "open"))
            for try await _ in stream.bytes { break }
        }

        // Then
        await fulfillment(of: [stopped], timeout: 5)
    }

    func test_bytes_wholeBody_arrivesInOrderAndEnds() async throws {
        // When
        let (stream, _) = try await transport.bytes(for: Self.request(route: "same"))
        var body: [UInt8] = []
        for try await byte in stream.bytes { body.append(byte) }

        // Then
        XCTAssertEqual(String(bytes: body, encoding: .utf8), "secret")
    }

    func test_bytes_readerCancelled_stopsReadingAnOpenStream() async throws {
        // Given: a reader waiting for the next byte of a stream that stays open.
        let (stream, _) = try await transport.bytes(for: Self.request(route: "open"))
        let reading = expectation(description: "The first bytes were read")
        let reader = Task {
            var count = 0
            for try await _ in stream.bytes {
                count += 1
                if count == 1 { reading.fulfill() }
            }
        }
        await fulfillment(of: [reading], timeout: 5)

        // When
        reader.cancel()

        // Then: the wait ends, whether as an end or as a cancellation.
        _ = await reader.result
        XCTAssertTrue(reader.isCancelled)
    }

    private static func request(route: String) -> URLRequest {
        let url = URL(string: "https://source.invalid/\(route)/rpc") ?? URL(fileURLWithPath: "/")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("secret", forHTTPHeaderField: "X-API-Key")
        return request
    }
}

private final class A2ARedirectFixtureURLProtocol: URLProtocol {
    nonisolated(unsafe) static var stopped: XCTestExpectation?

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        if url.path.hasPrefix("/open/") {
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )
            if let response {
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(": open\n\n".utf8))
            }
            return
        }
        if !url.path.hasPrefix("/final/") {
            redirect(url)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        guard let response else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((request.value(forHTTPHeaderField: "X-API-Key") ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        Self.stopped?.fulfill()
        Self.stopped = nil
    }

    private func redirect(_ url: URL) {
        let destination: String = switch url.path {
        case let path where path.hasPrefix("/cross/"): "https://destination.invalid/final\(path)"
        case let path where path.hasPrefix("/downgrade/"): "http://source.invalid/final\(path)"
        default: "https://source.invalid/final\(url.path)"
        }
        guard let destinationURL = URL(string: destination),
              let response = HTTPURLResponse(
                  url: url, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": destination]
              ) else { return }
        var redirected = request
        redirected.url = destinationURL
        client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}

//
//  KagentHTTPClientTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import XCTest
@testable import openclient_llm

/// `KagentHTTPClient` against a stubbed `URLSession`: a unary call carries the Connect headers and
/// never follows a redirect to another origin, which would present the bearer token elsewhere.
@MainActor
final class KagentHTTPClientTests: XCTestCase {
    // MARK: - Properties

    private nonisolated static let rpcURL = "https://kagent.test/api/kagent.api.v1.SystemService/GetCurrentUser"

    private var configuration: URLSessionConfiguration!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubKagentURLProtocol.self] + (configuration.protocolClasses ?? [])
        self.configuration = configuration
        StubKagentURLProtocol.reset()
    }

    override func tearDown() async throws {
        StubKagentURLProtocol.reset()
        configuration = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_streamConfiguration_outlastsASilentTurnAndLeavesTheCallersAlone() {
        // Given
        let unaryTimeout = configuration.timeoutIntervalForRequest

        // When
        let stream = KagentHTTPClient.streamConfiguration(from: configuration)

        // Then
        XCTAssertEqual(stream.timeoutIntervalForRequest, KagentHTTPClient.streamIdleTimeout)
        XCTAssertGreaterThan(KagentHTTPClient.streamIdleTimeout, 600, "A slow tool call must not end the turn.")
        XCTAssertEqual(configuration.timeoutIntervalForRequest, unaryTimeout)
        XCTAssertTrue(stream.protocolClasses?.first == StubKagentURLProtocol.self, "It stays the caller's otherwise.")
    }

    func test_unary_sendsMethodHeadersAndBody() async throws {
        // Given
        StubKagentURLProtocol.answer(Self.rpcURL, with: .init(status: 200))
        let sut = KagentHTTPClient(configuration: configuration)

        // When
        _ = try await send(Self.request(), through: sut)

        // Then
        let sent = try XCTUnwrap(StubKagentURLProtocol.sentRequests.first)
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "authorization"), "Bearer access-1")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "content-type"), "application/grpc-web+proto")
        XCTAssertEqual(Self.body(of: sent), Data([0x00, 0x01]))
        XCTAssertEqual(sent.url?.absoluteString, Self.rpcURL)
    }

    func test_unary_redirectToAnotherOrigin_isRefusedWithoutASecondRequest() async throws {
        // Given: the kagent host answers with a redirect to another server
        StubKagentURLProtocol.answer(
            Self.rpcURL, with: .init(status: 302, redirectTo: "https://other.test/api/GetCurrentUser")
        )
        let sut = KagentHTTPClient(configuration: configuration)

        // When
        let response = try await send(Self.request(), through: sut)

        // Then: the redirected request is never made, so the token never reaches the other server.
        XCTAssertEqual(StubKagentURLProtocol.loadedURLs, [Self.rpcURL])
        XCTAssertEqual(StubKagentURLProtocol.authorizationHeaders, ["Bearer access-1"])
        XCTAssertEqual(response.code, Code.fromHTTPStatus(302))
    }

    func test_unary_redirectWithinSameOrigin_isFollowed() async throws {
        // Given
        let target = "https://kagent.test/api/moved/GetCurrentUser"
        StubKagentURLProtocol.answer(Self.rpcURL, with: .init(status: 302, redirectTo: target))
        StubKagentURLProtocol.answer(target, with: .init(status: 200))
        let sut = KagentHTTPClient(configuration: configuration)

        // When
        let response = try await send(Self.request(), through: sut)

        // Then
        XCTAssertEqual(StubKagentURLProtocol.loadedURLs, [Self.rpcURL, target])
        XCTAssertEqual(response.code, .ok)
    }

    func test_unary_httpStatusAndBodyArePassedToConnect() async throws {
        // Given
        StubKagentURLProtocol.answer(
            Self.rpcURL,
            with: .init(status: 401, headers: ["Content-Type": "application/grpc-web+proto"], body: Data([0x80]))
        )
        let sut = KagentHTTPClient(configuration: configuration)

        // When
        let response = try await send(Self.request(), through: sut)

        // Then
        XCTAssertEqual(response.code, .unauthenticated)
        XCTAssertEqual(response.headers["content-type"], ["application/grpc-web+proto"])
        XCTAssertEqual(response.message, Data([0x80]))
        XCTAssertNil(response.error)
    }

    func test_unary_connectionFailure_isUnavailableWithTheURLErrorAsItsCause() async throws {
        // Given
        StubKagentURLProtocol.answer(Self.rpcURL, with: nil)
        let sut = KagentHTTPClient(configuration: configuration)

        // When
        let response = try await send(Self.request(), through: sut)

        // Then: a `ConnectError`, which Connect hands on to the caller with its cause
        XCTAssertEqual(response.code, .unavailable)
        let error = try XCTUnwrap(response.error as? ConnectError)
        XCTAssertEqual(error.code, .unavailable)
        XCTAssertEqual((error.exception as? URLError)?.code, .notConnectedToInternet)
    }

    func test_unary_connectionFailure_reachesAConnectCallerAsServerUnreachable() async {
        // Given: nothing answers at the server's address, and the call goes through Connect
        let client = makeConnectClient()

        // When / Then
        await assertResolveThrows(.serverUnreachable, client: client)
    }

    func test_unary_httpFailure_reachesAConnectCallerAsAnAnswer() async {
        // Given: a server that answers, but with a failure
        StubKagentURLProtocol.answer(Self.rpcURL, with: .init(status: 503))
        let client = makeConnectClient()

        // When / Then: an answer is not an unreachable server
        await assertResolveThrows(.principalUnavailable, client: client)
    }

    // MARK: - Private

    /// A Connect client over the real `KagentHTTPClient`, so a test sees what a caller of an RPC sees.
    private func makeConnectClient() -> ProtocolClient {
        ProtocolClient(
            httpClient: KagentHTTPClient(configuration: configuration),
            config: ProtocolClientConfig(
                host: "https://kagent.test/api",
                networkProtocol: .grpcWeb,
                codec: ProtoCodec()
            )
        )
    }

    private func assertResolveThrows(
        _ expected: KagentAuthError,
        client: ProtocolClient,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await KagentPrincipalResolver.resolve(client: client)
            XCTFail("Expected the failure to throw", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? KagentAuthError, expected, file: file, line: line)
        }
    }

    private nonisolated static func request() -> HTTPRequest<Data?> {
        return HTTPRequest(
            url: URL(string: rpcURL) ?? URL(fileURLWithPath: "/"),
            headers: ["authorization": ["Bearer access-1"], "content-type": ["application/grpc-web+proto"]],
            message: Data([0x00, 0x01]),
            method: .post,
            trailers: [:],
            idempotencyLevel: .unknown
        )
    }

    /// `URLSession` hands a custom protocol the body as a stream rather than as `Data`.
    private nonisolated static func body(of request: URLRequest) -> Data? {
        if let httpBody = request.httpBody { return httpBody }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }

    private func send(
        _ request: HTTPRequest<Data?>,
        through client: KagentHTTPClient
    ) async throws -> HTTPResponse {
        let responded = expectation(description: "response")
        let recorder = ResponseRecorder()
        _ = client.unary(request: request, onMetrics: { _ in }, onResponse: { response in
            recorder.record(response)
            responded.fulfill()
        })
        await fulfillment(of: [responded], timeout: 5)
        return try XCTUnwrap(recorder.response)
    }
}

// MARK: - ResponseRecorder

/// Holds the response the client handed to Connect.
/// Safety: `response` is only read or written while holding `lock`.
private nonisolated final class ResponseRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: HTTPResponse?

    var response: HTTPResponse? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func record(_ response: HTTPResponse) {
        lock.lock()
        stored = response
        lock.unlock()
    }
}

// MARK: - StubKagentURLProtocol

/// Answers kagent requests from a fixed table and records what was loaded; nothing reaches a network.
private nonisolated final class StubKagentURLProtocol: URLProtocol {
    struct Answer {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        /// A 302 to this URL, handed to `URLSession` the way a redirecting server would be.
        var redirectTo: String?
    }

    // Safety: `answers`, `sentRequests`, and `loadedURLs` are only read or written while holding `lock`.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var sent: [URLRequest] = []
    nonisolated(unsafe) private static var loaded: [String] = []

    static func answer(_ url: String, with answer: Answer?) {
        lock.lock()
        defer { lock.unlock() }
        answers[url] = answer
    }

    static var sentRequests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return sent
    }

    static var loadedURLs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return loaded
    }

    static var authorizationHeaders: [String?] {
        lock.lock()
        defer { lock.unlock() }
        return sent.map { $0.value(forHTTPHeaderField: "authorization") }
    }

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        answers = [:]
        sent = []
        loaded = []
    }

    override static func canInit(with request: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.record(request)
        let url = request.url?.absoluteString ?? ""
        guard let answer = Self.answer(for: url),
              let response = HTTPURLResponse(
                url: request.url ?? URL(fileURLWithPath: "/"),
                statusCode: answer.status,
                httpVersion: nil,
                headerFields: answer.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if let redirectTo = answer.redirectTo, let destination = URL(string: redirectTo) {
            var redirected = request
            redirected.url = destination
            client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
    }

    private static func answer(for url: String) -> Answer? {
        lock.lock()
        defer { lock.unlock() }
        return answers[url]
    }

    private static func record(_ request: URLRequest) {
        lock.lock()
        sent.append(request)
        loaded.append(request.url?.absoluteString ?? "")
        lock.unlock()
    }
}

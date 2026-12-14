//
//  DirectMCPRepositoryRecoveryTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class DirectMCPRepositoryRecoveryTests: XCTestCase {
    // MARK: - Properties

    private var server: RecoveryFixtureServer!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        server = RecoveryFixtureServer()
        RecoveryFixtureURLProtocol.registry.server = server
    }

    override func tearDown() async throws {
        RecoveryFixtureURLProtocol.registry.server = nil
        server = nil
        try await super.tearDown()
    }

    // MARK: - OAuth recovery

    func test_executeTool_tokenExpiredMidSession_refreshesAndRetries() async throws {
        // Given
        let (sut, configuration) = makeSUT(authType: .oauth)
        _ = try await sut.fetchTools(serverId: configuration.id.uuidString)
        server.acceptedToken = "access-2"

        // When
        let result = try await sut.executeTool(
            serverId: configuration.id.uuidString, toolName: "echo", arguments: "{}"
        )

        // Then
        XCTAssertEqual(result, "hello")
    }

    func test_fetchTools_legacyStreamRejectsExpiredToken_refreshesAndRetries() async throws {
        // Given
        server.acceptedToken = "access-2"
        let (sut, configuration) = makeSUT(transport: .legacySSE, authType: .oauth)

        // When
        let tools = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        XCTAssertEqual(tools.map(\.name), ["echo"])
    }

    // MARK: - Session requests

    func test_executeTool_parallelCalls_useDistinctRequestIDs() async throws {
        // Given
        let (sut, configuration) = makeSUT()
        let serverId = configuration.id.uuidString
        _ = try await sut.fetchTools(serverId: serverId)

        // When
        async let first = sut.executeTool(serverId: serverId, toolName: "echo", arguments: "{}")
        async let second = sut.executeTool(serverId: serverId, toolName: "echo", arguments: "{}")
        _ = try await [first, second]

        // Then
        let requestIDs = server.requestIDs
        XCTAssertEqual(requestIDs.count, 4)
        XCTAssertEqual(Set(requestIDs).count, requestIDs.count)
    }

    // MARK: - Legacy stream

    func test_fetchTools_legacyStream_closesConnectionAfterResponse() async throws {
        // Given
        let closed = expectation(description: "The event stream is closed")
        server.onStreamClosed = { closed.fulfill() }
        let (sut, configuration) = makeSUT(transport: .legacySSE)

        // When
        _ = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        await fulfillment(of: [closed], timeout: 5)
    }

    func test_fetchTools_legacyEndpointOnAnotherOrigin_throwsWithoutSendingCredentials() async {
        // Given
        server.legacyEndpoint = "https://attacker.test/messages"
        let (sut, configuration) = makeSUT(transport: .legacySSE, authType: .oauth)

        // When
        do {
            _ = try await sut.fetchTools(serverId: configuration.id.uuidString)
            XCTFail("Expected the endpoint to be rejected")
        } catch {
            // Then
            XCTAssertEqual(error as? DirectMCPError, .untrustedEndpoint)
            XCTAssertFalse(server.requestedHosts.contains("attacker.test"))
        }
    }

    // MARK: - Helpers

    private func makeSUT(
        transport: MCPServerTransport = .streamableHTTP,
        authType: MCPServerAuthType = .none
    ) -> (sut: DirectMCPRepository, configuration: MCPServerConfiguration) {
        let configuration = MCPServerConfiguration(
            id: UUID(),
            displayName: "Fixture",
            url: "https://fixture.test/mcp",
            transport: transport,
            authType: authType,
            updatedAt: Date(timeIntervalSince1970: 1_000)
        )
        let serverId = configuration.id.uuidString
        let settings = MockSettingsManager()
        settings.personalMCPServers = [configuration]
        settings.setPersonalMCPServerOAuthMetadata(
            MCPServerOAuthMetadata(
                authorizationEndpoint: "https://fixture.test/authorize",
                tokenEndpoint: "https://fixture.test/token",
                issuer: nil,
                accessTokenExpirationDate: nil
            ),
            serverId: serverId
        )
        let keychain = MockKeychainManager()
        if authType == .oauth {
            keychain.setMCPServerOAuthCredentials(
                accessToken: "access-1", refreshToken: "refresh-1", serverId: serverId
            )
            keychain.setMCPServerOAuthClient(clientID: "client", clientSecret: nil, serverId: serverId)
            if server.acceptedToken == nil { server.acceptedToken = "access-1" }
        }
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [RecoveryFixtureURLProtocol.self]
        let sut = DirectMCPRepository(
            litellmRepository: FixtureLiteLLMRepository(servers: [], tools: []),
            session: URLSession(configuration: sessionConfiguration),
            settingsManager: settings,
            keychainManager: keychain,
            mcpOAuthManager: MCPOAuthManager(settingsManager: settings, keychainManager: keychain) { _ in
                MCPOAuthTokens(accessToken: "access-2", refreshToken: "refresh-2", expirationDate: nil)
            }
        )
        return (sut, configuration)
    }
}

// MARK: - Fixture Server

// Safety: all mutable state is guarded by the lock; the stream is only written while holding it.
private nonisolated final class RecoveryFixtureServer: @unchecked Sendable {
    private struct State {
        var acceptedToken: String?
        var legacyEndpoint = "/messages"
        var onStreamClosed: (@Sendable () -> Void)?
        var requestIDs: [Int] = []
        var requestedHosts: Set<String> = []
        var stream: RecoveryFixtureURLProtocol?
    }

    private let lock = NSLock()
    private var state = State()

    var acceptedToken: String? {
        get { lock.withLock { state.acceptedToken } }
        set { lock.withLock { state.acceptedToken = newValue } }
    }
    var legacyEndpoint: String {
        get { lock.withLock { state.legacyEndpoint } }
        set { lock.withLock { state.legacyEndpoint = newValue } }
    }
    var onStreamClosed: (@Sendable () -> Void)? {
        get { lock.withLock { state.onStreamClosed } }
        set { lock.withLock { state.onStreamClosed = newValue } }
    }
    var requestIDs: [Int] { lock.withLock { state.requestIDs } }
    var requestedHosts: Set<String> { lock.withLock { state.requestedHosts } }

    func handle(_ connection: RecoveryFixtureURLProtocol) {
        let request = connection.request
        lock.withLock { _ = state.requestedHosts.insert(request.url?.host ?? "") }
        if let acceptedToken, request.value(forHTTPHeaderField: "Authorization") != "Bearer \(acceptedToken)" {
            connection.respond(status: 401)
            return
        }
        guard request.httpMethod == "POST" else {
            lock.withLock { state.stream = connection }
            // Leaves the stream open, as a real server does.
            connection.startEventStream(firstEvent: "event: endpoint\ndata: \(legacyEndpoint)\n\n")
            return
        }
        guard let message = connection.message, let id = message["id"] as? Int else {
            connection.respond(status: 202)
            return
        }
        lock.withLock { state.requestIDs.append(id) }
        let result = switch message["method"] as? String {
        case "initialize": #"{"protocolVersion":"2025-06-18","capabilities":{}}"#
        case "tools/list": #"{"tools":[{"name":"echo","inputSchema":{"type":"object"}}]}"#
        default: #"{"content":[{"type":"text","text":"hello"}]}"#
        }
        let payload = #"{"jsonrpc":"2.0","id":\#(id),"result":\#(result)}"#
        if request.url?.path == "/messages" {
            connection.respond(status: 202)
            lock.withLock { state.stream }?.send(event: "data: \(payload)\n\n")
        } else {
            connection.respond(status: 200, body: payload)
        }
    }

    func connectionDidStop(_ connection: RecoveryFixtureURLProtocol) {
        let callback = lock.withLock { () -> (@Sendable () -> Void)? in
            guard state.stream === connection else { return nil }
            state.stream = nil
            return state.onStreamClosed
        }
        callback?()
    }
}

// Safety: the reference is guarded by the lock.
private nonisolated final class RecoveryFixtureRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var current: RecoveryFixtureServer?

    var server: RecoveryFixtureServer? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

private nonisolated final class RecoveryFixtureURLProtocol: URLProtocol, @unchecked Sendable {
    static let registry = RecoveryFixtureRegistry()

    var message: [String: Any]? {
        guard let stream = request.httpBodyStream else {
            return request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        stream.open()
        defer { stream.close() }
        return try? JSONSerialization.jsonObject(with: stream) as? [String: Any]
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() { Self.registry.server?.handle(self) }
    override func stopLoading() { Self.registry.server?.connectionDidStop(self) }

    func respond(status: Int, body: String = "") {
        start(status: status, contentType: "application/json")
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    func startEventStream(firstEvent: String) {
        start(status: 200, contentType: "text/event-stream")
        send(event: firstEvent)
    }

    func send(event: String) {
        client?.urlProtocol(self, didLoad: Data(event.utf8))
    }

    private func start(status: Int, contentType: String) {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": contentType]
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }
}

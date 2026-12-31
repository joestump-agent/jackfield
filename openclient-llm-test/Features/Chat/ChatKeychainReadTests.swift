//
//  ChatKeychainReadTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Counts the Keychain reads behind a chat, through the real settings and Keychain managers.
@MainActor
final class ChatKeychainReadTests: XCTestCase {
    // MARK: - Properties

    private var store: MockKeychainItemStore!
    private var cache: KeychainCache!
    private var defaults: UserDefaults!
    private var suiteName: String!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        store = MockKeychainItemStore()
        cache = KeychainCache()
        suiteName = "ChatKeychainReadTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        XCTAssertTrue(makeSettings().setServerConfiguration(
            serverBaseURL: "https://one.example.com", apiKey: "first-key", customHeaders: [], chatIDHeaderName: nil
        ))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        cache = nil
        store = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Streaming

    func test_streamedReply_anyLength_makesTheSameNumberOfReads() async throws {
        // When
        let short = try await readsWhileStreaming(tokenCount: 5)
        let long = try await readsWhileStreaming(tokenCount: 500)

        // Then
        XCTAssertEqual(short, long)
        XCTAssertLessThanOrEqual(long, 1)
    }

    func test_streamedReply_keyChangedInAnotherChat_stopsTheRun() async throws {
        // Given
        let api = MockAPIClient()
        let source = AsyncThrowingStream<Data, Error>.makeStream()
        api.streamOverride = source.stream
        defer { source.continuation.finish() }
        var received = 0
        source.continuation.yield(try AgentStreamingFixture.chunk(content: "Hello"))

        // When
        do {
            for try await event in try makeRun(api: api, settings: makeSettings()) {
                guard case .token = event else { continue }
                received += 1
                makeSettings().setAPIKey("second-key")
                source.continuation.yield(try AgentStreamingFixture.chunk(content: " again"))
            }
            XCTFail("Expected the run to stop")
        } catch {
            // Then
            XCTAssertEqual(error as? AgentStreamError, .configurationChanged)
        }
        XCTAssertEqual(received, 1)
    }

    func test_request_serverAndKeyChanged_everyOpenChatUsesTheNewOnesNext() async throws {
        // Given
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RequestEchoURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let chats = (0..<3).map { _ in
            APIClient(session: session, settingsManager: makeSettings(), chatID: UUID())
        }
        for chat in chats {
            let echo: RequestEcho = try await chat.request(endpoint: "echo", method: .get, body: nil)
            XCTAssertEqual(echo, RequestEcho(host: "one.example.com", authorization: "Bearer first-key"))
        }

        // When
        XCTAssertTrue(makeSettings().setServerConfiguration(
            serverBaseURL: "https://two.example.com", apiKey: "second-key", customHeaders: [], chatIDHeaderName: nil
        ))

        // Then
        for chat in chats {
            let echo: RequestEcho = try await chat.request(endpoint: "echo", method: .get, body: nil)
            XCTAssertEqual(echo, RequestEcho(host: "two.example.com", authorization: "Bearer second-key"))
        }
    }

    // MARK: - Tests — MCP tools

    func test_toggleMCPTool_manyTools_makesNoKeychainReads() throws {
        // Given
        let settings = makeSettings()
        let tools = makeTools(count: 200)
        let revision = settings.beginMCPToolDiscovery()
        let keys = MCPToolPermissionKeys(settingsManager: settings)
        XCTAssertTrue(settings.publishMCPToolDiscovery(
            revision: revision,
            configurationKeys: Dictionary(uniqueKeysWithValues: tools.map { ($0.id, keys.key(for: $0)) }),
            enabledToolIds: tools.map(\.id),
            servers: [MCPServerInfo(serverId: "github", serverName: "GitHub", description: nil, allowedTools: nil)],
            failedServerIds: []
        ))
        let model = LLMModel(id: "gpt-4", capabilities: [.functionCalling])
        let chat = ChatViewModel(
            state: .loaded(ChatViewModel.LoadedState(
                selectedModel: model, availableModels: [model],
                availableMCPTools: tools, enabledMCPToolIds: Set(tools.map(\.id)),
                mcpDiscoveryScope: settings.getMCPAuthorizationScope(), mcpDiscoveryRevision: revision
            )),
            fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
            settingsManager: settings
        )
        chat.refreshMCPToolSettings()
        let before = store.readCount

        // When: the toggle, then the passes its notification runs in every open chat.
        chat.toggleMCPTool(toolId: tools[0].id, enabled: false)
        XCTAssertFalse(chat.mcpConfigurationNeedsRefresh())
        chat.refreshMCPToolSettings()

        // Then
        XCTAssertEqual(store.readCount - before, 0)
        guard case .loaded(let state) = chat.state else { return XCTFail("Expected loaded state") }
        XCTAssertEqual(state.enabledMCPToolIds.count, 199)
    }

    func test_mcpToolPasses_manyTools_readTheSettingsOncePerPass() {
        // Given
        let settings = MockSettingsManager()
        let tools = makeTools(count: 200)
        let chat = ChatViewModel(
            state: .loaded(ChatViewModel.LoadedState(availableMCPTools: tools)), settingsManager: settings
        )
        let before = settings.personalMCPServersReadCount

        // When
        _ = chat.mcpToolPermissions(for: tools)
        _ = chat.mcpToolConfigurationKeys(for: tools)

        // Then
        XCTAssertEqual(settings.personalMCPServersReadCount - before, 2)
    }

    // MARK: - Helpers

    private func makeSettings() -> SettingsManager {
        SettingsManager(
            defaults: defaults, keychainManager: KeychainManager(service: "tests", itemStore: store, cache: cache)
        )
    }

    private func makeTools(count: Int) -> [MCPToolInfo] {
        (0..<count).map {
            MCPToolInfo(
                name: "tool_\($0)", description: nil, serverId: "github", serverName: "GitHub", inputSchema: nil
            )
        }
    }

    private func readsWhileStreaming(tokenCount: Int) async throws -> Int {
        let api = MockAPIClient()
        api.streamResponses = [
            try (0..<tokenCount).map { try AgentStreamingFixture.chunk(content: "word \($0) ") }
                + [try AgentStreamingFixture.chunk(content: "end", finish: "stop")]
        ]
        let before = store.readCount
        var tokens = 0
        for try await event in try makeRun(api: api, settings: makeSettings()) {
            if case .token = event { tokens += 1 }
        }
        XCTAssertEqual(tokens, tokenCount + 1)
        return store.readCount - before
    }

    private func makeRun(
        api: MockAPIClient, settings: SettingsManager
    ) throws -> AsyncThrowingStream<AgentEvent, Error> {
        let chat = ChatViewModel(state: .loaded(ChatViewModel.LoadedState()), settingsManager: settings)
        let engine = try XCTUnwrap(chat.turnEngine as? ChatCompletionsTurnEngine)
        let messages = [ChatMessage(role: .user, content: "Hello")]
        let context = engine.agentToolContext(for: ChatTurnRequest(
            chatID: UUID(),
            assistantMessageID: UUID(),
            messages: messages,
            model: LLMModel(id: "gpt-4", capabilities: [.functionCalling]),
            parameters: .default,
            systemPrompt: "",
            contextWindowTokens: nil,
            contextSummary: nil,
            contextSummaryCursorMessageID: nil,
            isPrivateChat: false,
            toolRegistry: ToolRegistry(tools: []),
            workspaceContext: "",
            applyCompaction: { _, _, _ in }
        ))
        let repository = ChatRepository(apiClient: api, attachmentRepository: MockAttachmentRepository())
        return AgentStreamUseCase(repository: repository, chunkDelay: .zero).execute(
            messages: messages, model: "gpt-4", parameters: .default, toolContext: context
        )
    }
}

nonisolated private struct RequestEcho: Codable, Equatable, Sendable {
    let host: String?
    let authorization: String?
}

private final class RequestEchoURLProtocol: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let echo = RequestEcho(
            host: request.url?.host(), authorization: request.value(forHTTPHeaderField: "Authorization")
        )
        guard let url = request.url, let data = try? JSONEncoder().encode(echo),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

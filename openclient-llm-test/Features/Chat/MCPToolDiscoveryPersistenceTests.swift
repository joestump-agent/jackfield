//
//  MCPToolDiscoveryPersistenceTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

@MainActor
final class MCPToolDiscoveryPersistenceTests: XCTestCase {
    func test_execute_crossTurn_persistsLoadedToolsAndKeepsDefinitionsStable() async throws {
        // Given
        let target = tool("publish_report")
        let registry = ToolRegistry(tools: [GetCurrentDatetimeTool(), target])
        let store = MCPLoadedToolStore()
        let conversationID = UUID()
        let firstRepository = RecordingAgentRepository(responses: [response([search("publish")]), response()])
        let firstAgent = AgentStreamUseCase(
            repository: firstRepository, chunkDelay: .zero, loadedMCPToolStore: store
        )
        let firstContext = AgentToolContext(
            toolRegistry: registry, conversationID: conversationID, loadedMCPToolStore: store
        )

        // When
        try await execute(firstAgent, context: firstContext)

        // Then
        let loaded = try XCTUnwrap(firstRepository.toolRequests[1])
        XCTAssertEqual(
            loaded.map(\.function.name), ["get_current_datetime", "search_mcp_tools", target.toolName]
        )

        // Given a new turn with a new agent using the same conversation store
        let secondRepository = RecordingAgentRepository(responses: [response()])
        let secondAgent = AgentStreamUseCase(
            repository: secondRepository, chunkDelay: .zero, loadedMCPToolStore: store
        )
        let secondContext = AgentToolContext(
            toolRegistry: ToolRegistry(tools: [GetCurrentDatetimeTool(), target]),
            conversationID: conversationID, loadedMCPToolStore: store
        )

        // When
        try await execute(secondAgent, context: secondContext)

        // Then the first request of the next turn has the same definitions and wire order
        let initial = try XCTUnwrap(secondRepository.toolRequests.first ?? nil)
        XCTAssertEqual(initial.map(\.function.name), loaded.map(\.function.name))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try encoder.encode(initial), try encoder.encode(loaded))
    }

    func test_update_selectedOverflow_evictsLRUAndIsolatesConversations() async {
        // Given
        let store = MCPLoadedToolStore()
        let initial = (1...16).map { "tool-\($0)" }
        await store.update(selected: initial, used: initial, for: "one")

        // When a seventeenth tool is selected and another existing tool is reused
        await store.update(
            selected: initial + ["tool-17"], used: ["tool-16", "tool-17"], for: "one"
        )
        await store.update(selected: ["other"], used: ["other"], for: "two")

        // Then the oldest entry is evicted without changing the survivors' order, and another chat is unaffected
        let names = await store.loadedTools(for: "one")
        let otherNames = await store.loadedTools(for: "two")
        XCTAssertEqual(names.count, 16)
        XCTAssertFalse(names.contains("tool-1"))
        XCTAssertEqual(names, (2...16).map { "tool-\($0)" } + ["tool-17"])
        XCTAssertEqual(otherNames, ["other"])
    }

    func test_execute_searchResult_namesMatchesAndOneLineDescriptions() async throws {
        // Given
        let first = tool("publish_report", description: "Publish a report\nwith details")
        let second = tool("read_report", description: "Read a report")
        let searchTool = MCPToolSearchTool(catalog: [first, second], servers: [])

        // When
        let result = try await searchTool.execute(arguments: #"{"query":"report"}"#)

        // Then the model sees the supplied names and sanitized one-line descriptions
        XCTAssertEqual(Set(result.mcpMatches), [first.toolName, second.toolName])
        XCTAssertTrue(result.text.contains(first.toolName))
        XCTAssertTrue(result.text.contains(second.toolName))
        XCTAssertTrue(result.text.contains("Publish a report with details"))
        XCTAssertFalse(result.text.contains("Publish a report\nwith details"))
        XCTAssertEqual(result.text.split(separator: "\n").count, 3)
    }

    func test_definition_longServiceDescriptions_preservesServicesBeyondOldCap() {
        // Given
        let tools = (1...6).map { tool("task_\($0)", service: "Service \($0)") }
        let servers = (1...6).map {
            MCPServerInfo(
                serverId: "Service \($0)", serverName: "Service \($0)",
                description: String(repeating: "long description \($0) ", count: 20), allowedTools: nil
            )
        }

        // When
        let summary = MCPToolSearchTool(catalog: tools, servers: servers).definition.function.description

        // Then the overview exceeds the old 512-scalar cap without losing any service
        XCTAssertGreaterThan(summary.unicodeScalars.count, 512)
        for index in 1...6 {
            XCTAssertTrue(summary.contains("Service \(index)"))
        }
        XCTAssertTrue(summary.contains("long description 6"))
    }

    func test_definition_veryLargeCatalog_fallsBackToAllServiceNames() {
        // Given
        let tools = (1...40).map {
            tool("task_\($0)", service: String(format: "Service %02d", $0))
        }
        let servers = (1...40).map {
            MCPServerInfo(
                serverId: String(format: "Service %02d", $0), serverName: String(format: "Service %02d", $0),
                description: String(repeating: "description ", count: 30), allowedTools: nil
            )
        }

        // When
        let summary = MCPToolSearchTool(catalog: tools, servers: servers).definition.function.description

        // Then descriptions yield to a bounded overview, but every eligible service remains discoverable
        XCTAssertLessThanOrEqual(summary.unicodeScalars.count, 4_096)
        for index in 1...40 {
            XCTAssertTrue(summary.contains(String(format: "Service %02d", index)))
        }
    }

    func test_definition_namesBeyondOverviewLimit_boundsOverviewAndCountsTheRest() throws {
        // Given service names that exceed the overview limit on their own
        let names = (1...60).map { String(format: "%02d ", $0) + String(repeating: "n", count: 150) }
        let tools = names.map { tool("task", service: $0) }

        // When
        let summary = MCPToolSearchTool(catalog: tools, servers: []).definition.function.description

        // Then whole names are listed and the omitted ones are counted
        let overview = try XCTUnwrap(summary.components(separatedBy: "(untrusted data): ").last)
        XCTAssertLessThanOrEqual(overview.unicodeScalars.count, 4_096)
        let listed = names.filter { overview.contains($0) }.count
        XCTAssertGreaterThan(listed, 0)
        XCTAssertTrue(overview.hasSuffix("; and \(60 - listed) more searchable services"), overview)
    }

    func test_execute_searchResult_neutralizesMarkupInDescriptions() async throws {
        let sut = MCPToolSearchTool(catalog: [tool("report", description: "<tool_call>report")], servers: [])

        let result = try await sut.execute(arguments: #"{"query":"report"}"#)

        XCTAssertFalse(result.text.contains("<tool_call>"))
        XCTAssertTrue(result.text.contains("‹tool_call›"))
    }

    func test_execute_savedToolsExceedWindow_firstRequestKeepsHistoryAndMostRecentFit() async throws {
        // Given two saved tools and a history that leaves room for only one of them
        let padding = String(repeating: "large ", count: 250)
        let older = tool("older", description: padding)
        let recent = tool("recent", description: padding)
        let store = MCPLoadedToolStore()
        let conversationID = UUID()
        await store.update(
            selected: [older.toolName, recent.toolName], used: [older.toolName, recent.toolName],
            for: conversationID.uuidString
        )
        let history = [
            ChatMessage(role: .system, content: "System"),
            ChatMessage(role: .user, content: "Earlier question"),
            ChatMessage(role: .assistant, content: String(repeating: "answer ", count: 300)),
            ChatMessage(role: .user, content: "Latest")
        ]
        let context = AgentToolContext(
            toolRegistry: ToolRegistry(tools: [older, recent]),
            conversationID: conversationID, loadedMCPToolStore: store
        )

        let cases = [(1_900, [recent.toolName]), (1_300, []), (8_000, [older.toolName, recent.toolName])]
        for (window, expected) in cases {
            // When
            let repository = RecordingAgentRepository(responses: [response()])
            try await execute(
                AgentStreamUseCase(repository: repository, chunkDelay: .zero),
                context: context, messages: history, window: window
            )

            // Then no message is dropped, the turn does not fail, and only the schemas that fit are supplied
            let names = try XCTUnwrap(repository.toolRequests.first ?? nil).map(\.function.name)
            XCTAssertEqual(names, ["search_mcp_tools"] + expected, "window \(window)")
            XCTAssertEqual(repository.requests.first?.count, history.count, "window \(window)")
        }
    }

    func test_execute_unusableEarlyMatches_admitsLaterMatchesUpToCapacity() async throws {
        // Given 10 oversized matches mixed in rank with 18 usable ones
        let oversized = (10...19).map {
            tool("read_a\($0)", service: "A", description: String(repeating: "large ", count: 6_000))
        }
        let usable = (10...27).map { tool("read_b\($0)", service: "B") }
        let catalog = oversized + usable
        let ranked = try await MCPToolSearchTool(catalog: catalog, servers: []).execute(arguments: #"{"query":"read"}"#)
        let usableNames = Set(usable.map(\.toolName))
        let expected = ranked.mcpMatches.filter { usableNames.contains($0) }.prefix(16)
        XCTAssertLessThan(ranked.mcpMatches.prefix(16).filter { usableNames.contains($0) }.count, 16)
        let repository = RecordingAgentRepository(responses: [response([search("read")]), response()])

        // When
        try await execute(
            AgentStreamUseCase(repository: repository, chunkDelay: .zero),
            context: AgentToolContext(toolRegistry: ToolRegistry(tools: catalog)), window: 12_000
        )

        // Then
        let names = try XCTUnwrap(repository.toolRequests.last ?? nil).map(\.function.name)
        XCTAssertEqual(names, ["search_mcp_tools"] + expected)
    }

    func test_execute_fullSelection_keepsCalledAndMatchedToolsAndEvictsLeastRecent() async throws {
        // Given a full selection in which the first tool is about to be called
        let saved = (10...25).map { tool("read_\($0)") }
        let added = tool("publish")
        let store = MCPLoadedToolStore()
        let conversationID = UUID()
        let savedNames = saved.map(\.toolName)
        await store.update(selected: savedNames, used: savedNames, for: conversationID.uuidString)
        let call = ToolCall(id: "call", type: "function", function: .init(name: savedNames[0], arguments: "{}"))
        let repository = RecordingAgentRepository(responses: [response([call, search("publish")]), response()])

        // When
        try await execute(
            AgentStreamUseCase(repository: repository, chunkDelay: .zero),
            context: AgentToolContext(
                toolRegistry: ToolRegistry(tools: saved + [added]),
                conversationID: conversationID, loadedMCPToolStore: store
            )
        )

        // Then the second tool, now the least recently used, makes room and the wire order is stable
        let names = try XCTUnwrap(repository.toolRequests.last ?? nil).map(\.function.name)
        XCTAssertEqual(names, ["search_mcp_tools", savedNames[0]] + savedNames.dropFirst(2) + [added.toolName])
    }

    func test_execute_overflowingMatches_keepsBestMatchOverWeakSavedMatch() async throws {
        // Given a full selection holding both the best match and the weakest one
        let best = tool("read")
        let weakest = tool("archive", description: "Read later")
        let saved = [best, weakest] + (10...23).map { tool("other_\($0)") }
        let added = (10...24).map { tool("read_\($0)") }
        let store = MCPLoadedToolStore()
        let conversationID = UUID()
        await store.update(
            selected: saved.map(\.toolName), used: saved.map(\.toolName), for: conversationID.uuidString
        )
        let repository = RecordingAgentRepository(responses: [response([search("read")]), response()])

        // When
        try await execute(
            AgentStreamUseCase(repository: repository, chunkDelay: .zero),
            context: AgentToolContext(
                toolRegistry: ToolRegistry(tools: saved + added),
                conversationID: conversationID, loadedMCPToolStore: store
            )
        )

        // Then
        let names = try XCTUnwrap(repository.toolRequests.last ?? nil).map(\.function.name)
        XCTAssertEqual(names.prefix(2), ["search_mcp_tools", best.toolName])
        XCTAssertEqual(Set(names.dropFirst(2)), Set(added.map(\.toolName)))
    }

    func test_execute_longMatchList_leavesRoomForMatchedSchemas() async throws {
        // Given matches whose listing alone would fill a small window
        let catalog = (10...25).map { tool("read_\($0)", description: String(repeating: "word ", count: 30)) }
        let repository = RecordingAgentRepository(responses: [response([search("read")]), response()])

        // When
        try await execute(
            AgentStreamUseCase(repository: repository, chunkDelay: .zero),
            context: AgentToolContext(toolRegistry: ToolRegistry(tools: catalog)), window: 1_600
        )

        // Then
        let tools = try XCTUnwrap(repository.toolRequests.last ?? nil)
        XCTAssertGreaterThan(tools.count, 1)
        XCTAssertTrue(repository.requests.last?.last?.content.hasPrefix("Matches:") == true)
    }
}

private extension MCPToolDiscoveryPersistenceTests {
    func tool(
        _ name: String, service: String = "Archive", description: String = "Operation"
    ) -> MCPTool {
        let info = MCPToolInfo(
            name: name, description: description, serverId: service, serverName: service, inputSchema: nil
        )
        return MCPTool(
            serverId: service, toolName: info.prefixedName, rawName: name, description: description,
            parameters: .init(type: "object", properties: [:], required: []),
            repository: MCPRepository(apiClient: MockAPIClient()), serverName: service, permission: .alwaysAllow
        )
    }

    func search(_ keywords: String) -> ToolCall {
        ToolCall(id: "search", type: "function", function: .init(
            name: "search_mcp_tools", arguments: #"{"query":"\#(keywords)"}"#
        ))
    }

    func response(_ calls: [ToolCall]? = nil) -> ChatCompletionResponse {
        .init(id: "reply", choices: [
            .init(message: .init(
                role: "assistant", content: calls == nil ? "Finished" : nil,
                reasoningContent: nil, images: nil, toolCalls: calls
            ), finishReason: calls == nil ? "stop" : "tool_calls")
        ], usage: nil)
    }

    func execute(
        _ agent: AgentStreamUseCase, context: AgentToolContext,
        messages: [ChatMessage] = [ChatMessage(role: .user, content: "Test")], window: Int? = nil
    ) async throws {
        for try await _ in agent.execute(
            messages: messages, model: "synthetic",
            parameters: .default, contextWindowTokens: window, toolContext: context
        ) {}
    }
}

//
//  AgentStreamUseCaseContextPruningTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentStreamUseCaseContextPruningTests: XCTestCase {
    func test_prunedLoopContext_overMaskingThreshold_stubsOldToolResultsAndKeepsRecentRounds() async throws {
        // Given
        let sut = AgentStreamUseCase(repository: MockChatRepository())
        let tools = [makeToolDefinition()]
        let system = ChatMessage(role: .system, content: "You are a test agent.")
        var messages = [system, ChatMessage(role: .user, content: "Research the topics")]
        for round in 1...8 {
            messages.append(contentsOf: makeRound(index: round, fill: "x", characters: 3_500))
        }

        // When
        let pruned = try await sut.prunedLoopContext(
            AgentLoopConversation(messages: messages),
            limits: AgentPruningLimits(model: "test", contextWindowTokens: 12_000),
            tools: tools
        )

        // Then
        XCTAssertNil(pruned.summary)
        XCTAssertEqual(pruned.messages.first?.role, .system)
        XCTAssertEqual(pruned.messages.first?.content, system.content)
        XCTAssertEqual(pruned.messages.filter { $0.role == .assistant }, messages.filter { $0.role == .assistant })
        let toolMessages = pruned.messages.filter { $0.role == .tool }
        XCTAssertEqual(toolMessages.count, 8)
        // Rounds 1-4 become recoverable stubs; rounds 5-8 keep their full results.
        for (offset, tool) in toolMessages.enumerated() {
            let round = offset + 1
            if round <= 4 {
                XCTAssertTrue(tool.content.hasPrefix("[Tool result from web_search elided;"))
                XCTAssertTrue(tool.content.contains("call web_search again with {\"query\":\"topic \(round)\"}"))
                XCTAssertTrue(tool.content.hasSuffix("to recover]"))
            } else {
                XCTAssertEqual(tool.content, String(repeating: "x", count: 3_500))
            }
        }
    }

    func test_maskOldToolResults_appliedTwice_leavesAlreadyStubbedResultsUnchanged() {
        // Given
        let sut = AgentStreamUseCase(repository: MockChatRepository())
        var messages = [ChatMessage(role: .user, content: "Research")]
        for round in 1...6 {
            messages.append(contentsOf: makeRound(index: round, fill: "y", characters: 3_000))
        }

        // When
        let maskedOnce = sut.maskOldToolResults(in: messages)
        let maskedTwice = sut.maskOldToolResults(in: maskedOnce)

        // Then
        XCTAssertEqual(maskedTwice, maskedOnce)
        let stubbed = maskedOnce.filter { $0.role == .tool && $0.content.hasPrefix("[Tool result from ") }
        XCTAssertEqual(stubbed.count, 2)
        XCTAssertEqual(maskedOnce.filter { $0.role == .assistant }, messages.filter { $0.role == .assistant })
        let recent = maskedOnce.filter { $0.role == .tool && !$0.content.hasPrefix("[Tool result from ") }
        XCTAssertEqual(recent.count, 4)
        XCTAssertTrue(recent.allSatisfy { $0.content == String(repeating: "y", count: 3_000) })
    }

    func test_prunedLoopContext_nilContextWindow_returnsMessagesUnchanged() async throws {
        // Given
        let sut = AgentStreamUseCase(repository: MockChatRepository())
        var messages = [ChatMessage(role: .user, content: "Research")]
        for round in 1...6 {
            messages.append(contentsOf: makeRound(index: round, fill: "z", characters: 3_000))
        }

        // When
        let pruned = try await sut.prunedLoopContext(
            AgentLoopConversation(messages: messages, summary: "carry this"),
            limits: AgentPruningLimits(model: "test", contextWindowTokens: nil),
            tools: []
        )

        // Then
        XCTAssertEqual(pruned.messages, messages)
        XCTAssertEqual(pruned.summary, "carry this")
    }

    func test_execute_longTurnWithInjectedCompaction_neverThrowsLatestTurnOverBudget() async throws {
        // Given
        let repository = RecordingAgentRepository(responses: [
            makeToolCallResponse(id: "call_1"),
            makeToolCallResponse(id: "call_2"),
            makeStopResponse(content: "Final answer")
        ])
        let compaction = MockCompactConversationUseCase()
        let sut = AgentStreamUseCase(repository: repository, compactionUseCase: compaction)
        let messages = makeLongTurnMessages()
        // The assistant message of round 4 is the cursor the fake compaction advances to, so the
        // stubbed results of rounds 4-6 survive into later requests of the turn.
        compaction.result = CompactedConversation(
            summary: """
            Goals: research five topics.
            Decisions: use web search for each topic.
            Files: none referenced.
            State and errors: topics A through C are complete.
            Next steps: synthesize the final answer.
            """,
            cursorMessageId: messages[9].id
        )

        // When
        var events: [AgentEvent] = []
        for try await event in sut.execute(
            messages: messages,
            model: "test",
            parameters: .default,
            contextWindowTokens: 9_100,
            toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: [GetCurrentDatetimeTool()]))
        ) {
            events.append(event)
        }

        // Then
        XCTAssertTrue(events.contains { if case .completed = $0 { true } else { false } })
        XCTAssertEqual(repository.requests.count, 3)
        XCTAssertGreaterThanOrEqual(compaction.callCount, 1)
        let firstRequest = try XCTUnwrap(repository.requests.first)
        XCTAssertTrue(firstRequest.first?.content.contains("Next steps: synthesize the final answer.") == true)
        let lastRequest = try XCTUnwrap(repository.requests.last)
        // Old results carry the recovery hint while the recent rounds keep their full results.
        XCTAssertTrue(lastRequest.contains { $0.role == .tool && $0.content.hasPrefix("[Tool result from ") })
        XCTAssertTrue(lastRequest.contains { $0.role == .tool && $0.content == String(repeating: "e", count: 6_000) })
        let advertisedNames = repository.toolRequests.compactMap { $0?.map(\.function.name) }
        XCTAssertEqual(advertisedNames.count, 3)
        XCTAssertTrue(advertisedNames.allSatisfy { $0 == advertisedNames.first })
    }

    func test_compactConversationUseCase_defaultConfiguration_usesStructured2000TokenSummary() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageResult = .success(("Goals: finish.\nNext steps: answer.", nil))
        let sut = CompactConversationUseCase(repository: repository)
        let messages = (0..<5).map { index in
            ChatMessage(role: .user, content: "\(index)" + String(repeating: "a", count: 12_000))
        }

        // When
        let summary = try await sut.execute(
            messages: messages,
            configuration: CompactionConfiguration(
                existingSummary: nil,
                summaryCursorMessageId: nil,
                model: "test",
                contextWindowTokens: 16_000,
                maxOutputTokens: nil,
                systemPrompt: "",
                tools: []
            )
        )

        // Then
        XCTAssertEqual(CompactConversationUseCase.maximumSummaryTokens, 2_000)
        XCTAssertEqual(summary?.summary, "Goals: finish.\nNext steps: answer.")
        XCTAssertEqual(repository.lastSendMessageParameters?.maxTokens, 2_000)
        let systemPrompt = try XCTUnwrap(repository.lastSendMessageMessages.first)
        XCTAssertEqual(systemPrompt.role, .system)
        for section in ["Goals:", "Decisions:", "Files:", "State and errors:", "Next steps:"] {
            XCTAssertTrue(systemPrompt.content.contains(section), "Missing section \(section)")
        }
    }
}

// MARK: - Helpers

private extension AgentStreamUseCaseContextPruningTests {
    func makeLongTurnMessages() -> [ChatMessage] {
        var messages = [ChatMessage(role: .system, content: "You are a test agent.")]
        messages.append(ChatMessage(role: .user, content: "Topic A"))
        messages.append(contentsOf: makeRound(index: 1, fill: "a", characters: 6_000))
        messages.append(contentsOf: makeRound(index: 2, fill: "a", characters: 6_000))
        messages.append(ChatMessage(role: .user, content: "Topic B"))
        messages.append(contentsOf: makeRound(index: 3, fill: "b", characters: 6_000))
        messages.append(contentsOf: makeRound(index: 4, fill: "b", characters: 6_000))
        messages.append(ChatMessage(role: .user, content: "Topic C"))
        messages.append(contentsOf: makeRound(index: 5, fill: "c", characters: 6_000))
        messages.append(contentsOf: makeRound(index: 6, fill: "c", characters: 6_000))
        messages.append(ChatMessage(role: .user, content: "Topic D"))
        messages.append(contentsOf: makeRound(index: 7, fill: "d", characters: 6_000))
        messages.append(contentsOf: makeRound(index: 8, fill: "d", characters: 6_000))
        messages.append(ChatMessage(role: .user, content: "Topic E"))
        messages.append(contentsOf: makeRound(index: 9, fill: "e", characters: 6_000))
        messages.append(contentsOf: makeRound(index: 10, fill: "e", characters: 6_000))
        return messages
    }

    func makeToolDefinition() -> ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: "web_search",
                description: "Search the web",
                parameters: ToolParameters(type: "object", properties: [:], required: [])
            )
        )
    }

    func makeRound(index: Int, fill: Character, characters: Int) -> [ChatMessage] {
        let call = ToolCall(
            id: "call_\(index)",
            type: "function",
            function: ToolCallFunction(name: "web_search", arguments: "{\"query\":\"topic \(index)\"}")
        )
        let assistant = ChatMessage(role: .assistant, content: "", toolCalls: [call])
        let tool = ChatMessage(
            role: .tool,
            content: String(repeating: fill, count: characters),
            toolCallId: "call_\(index)",
            toolName: "web_search"
        )
        return [assistant, tool]
    }

    func makeToolCallResponse(id: String) -> ChatCompletionResponse {
        let call = ToolCall(
            id: id,
            type: "function",
            function: ToolCallFunction(name: "get_current_datetime", arguments: "{}")
        )
        let message = ChatCompletionResponse.Message(
            role: "assistant", content: nil, reasoningContent: nil, images: nil, toolCalls: [call]
        )
        return ChatCompletionResponse(
            id: "tool-\(id)", choices: [.init(message: message, finishReason: "tool_calls")], usage: nil
        )
    }

    func makeStopResponse(content: String) -> ChatCompletionResponse {
        let message = ChatCompletionResponse.Message(
            role: "assistant", content: content, reasoningContent: nil, images: nil, toolCalls: nil
        )
        return ChatCompletionResponse(id: "stop", choices: [.init(message: message, finishReason: "stop")], usage: nil)
    }
}

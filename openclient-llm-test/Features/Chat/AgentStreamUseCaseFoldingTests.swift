//
//  AgentStreamUseCaseFoldingTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// A long turn whose tool-call arguments, which masking never touches, outgrow the context window.
@MainActor
final class AgentStreamUseCaseFoldingTests: XCTestCase {
    private static let summary = "Goals: ship it.\nNext steps: finish the last file."

    func test_execute_singleTurnOutgrowsWindow_foldsOldRoundsAndKeepsTheRequest() async throws {
        // Given
        let repository = makeRepository(rounds: 12)
        let summaries = MockChatRepository()
        summaries.sendMessageResult = .success((Self.summary, nil))
        let sut = AgentStreamUseCase(
            repository: repository,
            compactionUseCase: CompactConversationUseCase(repository: summaries),
            chunkDelay: .zero
        )

        // When
        let completed = try await run(sut, maxOutputTokens: 900)

        // Then
        XCTAssertTrue(completed)
        XCTAssertEqual(repository.requests.count, 13)
        XCTAssertEqual(summaries.lastSendMessageParameters?.maxTokens, 900)
        let last = try XCTUnwrap(repository.requests.last)
        XCTAssertTrue(last.first?.content.hasPrefix("You are a test agent.") == true)
        XCTAssertTrue(last.first?.content.contains("finish the last file") == true)
        XCTAssertEqual(last.filter { $0.role == .user }.map(\.content), ["Write the files"])
        let keptIDs = last.compactMap { $0.toolCalls?.first?.id }
        XCTAssertEqual(Array(keptIDs.suffix(4)), ["call_9", "call_10", "call_11", "call_12"])
        XCTAssertFalse(keptIDs.contains("call_1"))
        XCTAssertEqual(last.filter { $0.role == .tool }.compactMap(\.toolCallId), keptIDs)
    }

    func test_execute_smallWindowFoldsForALargeResult_leavesTheResultAUsefulSize() async throws {
        // Given — the fifth round needs a fold, and the model writes the longest summary that it may
        let repository = makeRepository(rounds: 5, argumentCharacters: 4_500)
        let summaries = VerboseSummaryRepository()
        let sut = AgentStreamUseCase(
            repository: repository,
            compactionUseCase: CompactConversationUseCase(repository: summaries),
            chunkDelay: .zero
        )

        // When
        let completed = try await run(sut, tools: [LargeFifthResultTool()])

        // Then
        XCTAssertTrue(completed)
        XCTAssertEqual(summaries.requestedTokens.count, 1)
        let result = try XCTUnwrap(repository.requests.last?.last)
        XCTAssertEqual(result.toolCallId, "call_5")
        XCTAssertGreaterThan(result.content.utf8.count, 1_500)
    }

    func test_execute_compactionFails_reportsTheTurnAsTooLong() async throws {
        // Given
        let compaction = MockCompactConversationUseCase()
        compaction.error = CompactConversationError.invalidSummaryResponse
        let sut = AgentStreamUseCase(
            repository: makeRepository(rounds: 12), compactionUseCase: compaction, chunkDelay: .zero
        )

        // When / Then
        do {
            _ = try await run(sut)
            XCTFail("Expected the turn to exceed the context window")
        } catch {
            guard case ChatContextError.latestTurnExceedsContextWindow = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(compaction.callCount, 1)
    }

    func test_prunedLoopContext_compactionFails_dropsOlderTurnsAndKeepsTheLatest() async throws {
        // Given
        let compaction = MockCompactConversationUseCase()
        compaction.error = CompactConversationError.invalidSummaryResponse
        let sut = AgentStreamUseCase(repository: MockChatRepository(), compactionUseCase: compaction)
        let latest = ChatMessage(role: .user, content: "Latest")

        // When
        let pruned = try await sut.prunedLoopContext(
            AgentLoopConversation(messages: [
                ChatMessage(role: .user, content: String(repeating: "a", count: 9_000)), latest
            ]),
            limits: AgentPruningLimits(model: "test", contextWindowTokens: 2_000),
            tools: []
        )

        // Then
        XCTAssertEqual(pruned.messages, [latest])
        XCTAssertNil(pruned.summary)
    }

    func test_prunedLoopContext_latestTurnOverBudget_neverFoldsTheLatestRequest() async throws {
        // Given
        let compaction = MockCompactConversationUseCase()
        let sut = AgentStreamUseCase(repository: MockChatRepository(), compactionUseCase: compaction)
        let messages = [ChatMessage(role: .user, content: String(repeating: "a", count: 9_000))]
        compaction.result = CompactedConversation(summary: "gone", cursorMessageId: messages[0].id)

        // When
        let pruned = try await sut.prunedLoopContext(
            AgentLoopConversation(messages: messages),
            limits: AgentPruningLimits(model: "test", contextWindowTokens: 2_000),
            tools: []
        )

        // Then
        XCTAssertEqual(pruned.messages, messages)
        XCTAssertEqual(compaction.callCount, 0)
    }

    func test_summarize_configurationChangedMidway_cancelsTheTurn() async throws {
        // Given
        let compaction = MockCompactConversationUseCase()
        var isCurrent = true
        compaction.onExecute = { _, _ in isCurrent = false }
        let sut = AgentStreamUseCase(repository: MockChatRepository(), compactionUseCase: compaction)

        // When / Then
        do {
            _ = try await sut.summarize(
                AgentLoopConversation(messages: [ChatMessage(role: .user, content: "Hi")]),
                retaining: [],
                systemPrompt: "",
                limits: AgentPruningLimits(
                    model: "test", contextWindowTokens: 2_000, isConfigurationCurrent: { isCurrent }
                ),
                tools: []
            )
            XCTFail("Expected the turn to stop")
        } catch {
            XCTAssertEqual(error as? AgentStreamError, .configurationChanged)
        }
    }
}

// MARK: - Helpers

private extension AgentStreamUseCaseFoldingTests {
    func run(
        _ sut: AgentStreamUseCase,
        maxOutputTokens: Int? = nil,
        tools: [any ChatToolProtocol] = [GetCurrentDatetimeTool()]
    ) async throws -> Bool {
        var completed = false
        for try await event in sut.execute(
            messages: [
                ChatMessage(role: .system, content: "You are a test agent."),
                ChatMessage(role: .user, content: "Write the files")
            ],
            model: "test",
            parameters: .default,
            contextWindowTokens: 8_000,
            toolContext: AgentToolContext(
                toolRegistry: ToolRegistry(tools: tools), maxOutputTokens: maxOutputTokens
            )
        ) {
            if case .completed = event { completed = true }
        }
        return completed
    }

    /// Each round spends about a third of `argumentCharacters` in estimated tokens on its arguments.
    func makeRepository(rounds: Int, argumentCharacters: Int = 3_000) -> RecordingAgentRepository {
        let calls = (1...rounds).map { round in
            let call = ToolCall(id: "call_\(round)", type: "function", function: ToolCallFunction(
                name: "get_current_datetime",
                arguments: "{\"note\":\"\(round)" + String(repeating: "a", count: argumentCharacters) + "\"}"
            ))
            return makeResponse(content: nil, toolCalls: [call])
        }
        return RecordingAgentRepository(responses: calls + [makeResponse(content: "Done", toolCalls: nil)])
    }

    func makeResponse(content: String?, toolCalls: [ToolCall]?) -> ChatCompletionResponse {
        let message = ChatCompletionResponse.Message(
            role: "assistant", content: content, reasoningContent: nil, images: nil, toolCalls: toolCalls
        )
        return ChatCompletionResponse(
            id: "response", choices: [.init(message: message, finishReason: "stop")], usage: nil
        )
    }
}

/// Answers the fifth call with more text than fits, and every other call with a few bytes.
private struct LargeFifthResultTool: ChatToolProtocol {
    var definition: ToolDefinition { GetCurrentDatetimeTool().definition }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        ToolExecutionResult(text: arguments.contains("\"5") ? String(repeating: "r", count: 12_000) : "ok")
    }
}

/// Fills the token limit of every summary request.
///
/// Safety: Only used within serialized @MainActor test methods.
private final class VerboseSummaryRepository: ChatRepositoryProtocol, @unchecked Sendable {
    private(set) var requestedTokens: [Int] = []

    func sendMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) async throws -> (String, TokenUsage?) {
        let limit = parameters.maxTokens ?? 0
        requestedTokens.append(limit)
        return (String(repeating: "s", count: limit * 3 - 100), nil)
    }

    func streamMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) -> AsyncThrowingStream<StreamChunk, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func agentCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        tools: [ToolDefinition]?
    ) async throws -> ChatCompletionResponse {
        throw APIError.networkError("Not configured")
    }
}

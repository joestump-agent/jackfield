//
//  AgentLoopBudgetTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentLoopBudgetTests: XCTestCase {
    func test_execute_codingBudget_completesATaskLongerThanTheStandardRoundCap() async throws {
        // Given — twenty tool rounds, then the answer
        let rounds = AgentLoopBudget.standard.maxIterations + 5
        let repository = ScriptedAgentRepository(responses: (0..<rounds).map { _ in toolCallResponse() } + [finalResponse()])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)

        // When
        var events: [AgentEvent] = []
        for try await event in sut.execute(
            messages: [ChatMessage(role: .user, content: "Fix the failing test")],
            model: "gpt-4",
            parameters: .default,
            toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: []), loopBudget: .coding)
        ) {
            events.append(event)
        }

        // Then
        XCTAssertTrue(events.contains { if case .completed = $0 { true } else { false } })
        XCTAssertEqual(repository.callCount, rounds + 1)
    }

    func test_execute_standardBudget_stopsTheSameTaskAtTheRoundCap() async throws {
        // Given
        let rounds = AgentLoopBudget.standard.maxIterations + 5
        let repository = ScriptedAgentRepository(responses: (0..<rounds).map { _ in toolCallResponse() } + [finalResponse()])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)

        // When
        var failure: Error?
        do {
            for try await _ in sut.execute(
                messages: [ChatMessage(role: .user, content: "Fix the failing test")],
                model: "gpt-4",
                parameters: .default,
                toolRegistry: ToolRegistry(tools: [])
            ) {}
        } catch {
            failure = error
        }

        // Then
        XCTAssertEqual(failure as? AgentStreamError, .iterationLimitReached)
        XCTAssertEqual(repository.callCount, AgentLoopBudget.standard.maxIterations)
    }

    func test_execute_codingBudget_acceptsMoreCallsInOneRoundThanTheStandardCap() async throws {
        // Given — one round with more calls than the standard per-round cap accepts
        let toolCalls = (0..<AgentLoopBudget.standard.maxToolCallsPerIteration + 4).map { toolCall(String($0)) }
        let repository = ScriptedAgentRepository(responses: [
            toolCallResponse(toolCalls: toolCalls), finalResponse()
        ])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)
        var skippedResults = 0

        // When
        for try await event in sut.execute(
            messages: [ChatMessage(role: .user, content: "Read everything")],
            model: "gpt-4",
            parameters: .default,
            toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: []), loopBudget: .coding)
        ) {
            if case .toolCallCompleted(_, let result, _) = event, result.contains("budget exceeded") {
                skippedResults += 1
            }
        }

        // Then
        XCTAssertEqual(skippedResults, 0)
    }

    // MARK: - Helpers

    private func toolCall(_ suffix: String) -> ToolCall {
        ToolCall(id: "call_\(suffix)", type: "function", function: ToolCallFunction(name: "noop", arguments: "{}"))
    }

    private func toolCallResponse(toolCalls: [ToolCall]? = nil) -> ChatCompletionResponse {
        let message = ChatCompletionResponse.Message(
            role: "assistant", content: nil, reasoningContent: nil, images: nil, toolCalls: toolCalls ?? [toolCall("1")]
        )
        return ChatCompletionResponse(
            id: "resp-tool", choices: [ChatCompletionResponse.Choice(message: message, finishReason: "tool_calls")], usage: nil
        )
    }

    private func finalResponse() -> ChatCompletionResponse {
        let message = ChatCompletionResponse.Message(
            role: "assistant", content: "Done", reasoningContent: nil, images: nil, toolCalls: nil
        )
        return ChatCompletionResponse(
            id: "resp-final", choices: [ChatCompletionResponse.Choice(message: message, finishReason: "stop")], usage: nil
        )
    }
}

/// Answers the agent loop with one scripted completion per round.
private final class ScriptedAgentRepository: ChatRepositoryProtocol, @unchecked Sendable {
    private let responses: [ChatCompletionResponse]
    private(set) var callCount = 0

    init(responses: [ChatCompletionResponse]) {
        self.responses = responses
    }

    func sendMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) async throws -> (String, TokenUsage?) { ("", nil) }

    func streamMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) -> AsyncThrowingStream<StreamChunk, Error> {
        AsyncThrowingStream { continuation in Task { continuation.finish() } }
    }

    func agentCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        tools: [ToolDefinition]?
    ) async throws -> ChatCompletionResponse {
        defer { callCount += 1 }
        return responses[min(callCount, responses.count - 1)]
    }
}

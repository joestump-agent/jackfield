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
    func test_budget_standardAndCodingLimits_keepDistinctValues() {
        // Given — the standard research budget and the in-flight coding budget
        // When
        let standard = AgentLoopBudget.standard
        let coding = AgentLoopBudget.coding

        // Then
        XCTAssertEqual(standard, AgentLoopBudget(maxIterations: 25, maxToolCalls: 50, maxToolCallsPerIteration: 8))
        XCTAssertEqual(coding, AgentLoopBudget(maxIterations: 100, maxToolCalls: 250, maxToolCallsPerIteration: 16))
    }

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
        var exhaustionMessages: [String] = []

        // When
        var failure: Error?
        do {
            for try await event in sut.execute(
                messages: [ChatMessage(role: .user, content: "Fix the failing test")],
                model: "gpt-4",
                parameters: .default,
                toolRegistry: ToolRegistry(tools: [])
            ) {
                if case .budgetExhausted(let message) = event { exhaustionMessages.append(message) }
            }
        } catch {
            failure = error
        }

        // Then
        XCTAssertEqual(failure as? AgentStreamError, .iterationLimitReached)
        XCTAssertEqual(repository.callCount, AgentLoopBudget.standard.maxIterations)
        XCTAssertEqual(exhaustionMessages.count, 1)
        guard let exhaustionMessage = exhaustionMessages.first else {
            XCTFail("Expected an exhaustion explanation")
            return
        }
        XCTAssertTrue(exhaustionMessage.contains("round budget"))
        XCTAssertTrue(
            exhaustionMessage.contains("\(AgentLoopBudget.standard.maxIterations - 1) tool calls"),
            exhaustionMessage
        )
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

    func test_execute_roundRunway_emitsEachThresholdOnceAndQueuesSystemNotices() async throws {
        // Given — eighteen tool rounds cross 75% and 90% of a twenty-round budget, then the answer
        let budget = AgentLoopBudget(maxIterations: 20, maxToolCalls: 100, maxToolCallsPerIteration: 8)
        let repository = ScriptedAgentRepository(
            responses: Array(repeating: toolCallResponse(), count: 18) + [finalResponse()]
        )
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)
        var warnings: [String] = []

        // When
        for try await event in sut.execute(
            messages: [ChatMessage(role: .user, content: "Research")],
            model: "gpt-4",
            parameters: .default,
            toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: []), loopBudget: budget)
        ) {
            if case .budgetWarning(let message) = event { warnings.append(message) }
        }

        // Then
        XCTAssertEqual(warnings.count, 2)
        XCTAssertTrue(warnings.allSatisfy {
            $0.contains("rounds") && $0.contains("tool calls") && $0.contains("minutes")
        })
        let notices = repository.requests.flatMap { $0 }.filter {
            $0.role == .system && $0.content.contains("Agent loop runway")
        }
        XCTAssertEqual(notices.count, 2)
        XCTAssertEqual(repository.callCount, 19)
    }

    func test_execute_toolRunway_emitsThresholdsAndNamesTheLimitAfterTheAnswer() async throws {
        // Given — parallel batches cross 75% and then exhaust a ten-call budget
        let budget = AgentLoopBudget(maxIterations: 20, maxToolCalls: 10, maxToolCallsPerIteration: 10)
        let repository = ScriptedAgentRepository(responses: [
            toolCallResponse(toolCalls: toolCalls(4, prefix: "a")),
            toolCallResponse(toolCalls: toolCalls(4, prefix: "b")),
            toolCallResponse(toolCalls: toolCalls(2, prefix: "c")),
            finalResponse()
        ])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)
        var warnings: [String] = []
        var exhaustionMessages: [String] = []

        // When
        for try await event in sut.execute(
            messages: [ChatMessage(role: .user, content: "Read in batches")],
            model: "gpt-4",
            parameters: .default,
            toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: []), loopBudget: budget)
        ) {
            if case .budgetWarning(let message) = event { warnings.append(message) }
            if case .budgetExhausted(let message) = event { exhaustionMessages.append(message) }
        }

        // Then
        XCTAssertEqual(warnings.count, 2)
        XCTAssertEqual(exhaustionMessages.count, 1)
        guard let exhaustionMessage = exhaustionMessages.first else {
            XCTFail("Expected an exhaustion explanation")
            return
        }
        // The answer is complete and no call was skipped, so the text claims neither.
        XCTAssertTrue(exhaustionMessage.contains("limit of 10 tool calls per turn"), exhaustionMessage)
        XCTAssertFalse(exhaustionMessage.contains("stopped"))
        XCTAssertFalse(exhaustionMessage.contains("skipped"))
    }

    func test_execute_answerAfterSkippedCalls_saysCallsWereSkippedInsteadOfStopped() async throws {
        // Given — a parallel batch exceeds the per-round cap; only the accepted calls ran
        let budget = AgentLoopBudget(maxIterations: 20, maxToolCalls: 100, maxToolCallsPerIteration: 2)
        let repository = ScriptedAgentRepository(responses: [
            toolCallResponse(toolCalls: toolCalls(3, prefix: "a")), finalResponse()
        ])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)
        var exhaustionMessages: [String] = []

        // When
        for try await event in sut.execute(
            messages: [ChatMessage(role: .user, content: "Read a batch")],
            model: "gpt-4",
            parameters: .default,
            toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: []), loopBudget: budget)
        ) {
            if case .budgetExhausted(let message) = event { exhaustionMessages.append(message) }
        }

        // Then
        XCTAssertEqual(exhaustionMessages.count, 1)
        guard let exhaustionMessage = exhaustionMessages.first else {
            XCTFail("Expected an exhaustion explanation")
            return
        }
        XCTAssertTrue(exhaustionMessage.hasPrefix("Some tool calls were skipped"), exhaustionMessage)
        XCTAssertTrue(exhaustionMessage.contains("limit of 2 per round"), exhaustionMessage)
        XCTAssertFalse(exhaustionMessage.contains("stopped"))
    }

    func test_execute_noAnswerAfterSkippedCalls_saysTheAgentStopped() async throws {
        // Given — the forced final completion asks for tools again instead of answering
        let budget = AgentLoopBudget(maxIterations: 20, maxToolCalls: 100, maxToolCallsPerIteration: 2)
        let repository = ScriptedAgentRepository(responses: [
            toolCallResponse(toolCalls: toolCalls(3, prefix: "a")), toolCallResponse()
        ])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)
        var exhaustionMessages: [String] = []
        var failure: Error?

        // When
        do {
            for try await event in sut.execute(
                messages: [ChatMessage(role: .user, content: "Read a batch")],
                model: "gpt-4",
                parameters: .default,
                toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: []), loopBudget: budget)
            ) {
                if case .budgetExhausted(let message) = event { exhaustionMessages.append(message) }
            }
        } catch {
            failure = error
        }

        // Then
        XCTAssertEqual(failure as? AgentStreamError, .iterationLimitReached)
        XCTAssertEqual(exhaustionMessages.count, 1)
        let message = try XCTUnwrap(exhaustionMessages.first)
        XCTAssertTrue(message.contains("The agent stopped because its per-round tool-call budget"), message)
        XCTAssertTrue(message.contains("2 tool calls"), message)
    }

    func test_execute_earlyFinalResponse_emitsNoRunwayWarnings() async throws {
        // Given — the turn finishes long before either threshold
        let budget = AgentLoopBudget(maxIterations: 20, maxToolCalls: 100, maxToolCallsPerIteration: 8)
        let repository = ScriptedAgentRepository(responses: [toolCallResponse(), finalResponse()])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)
        var warnings: [String] = []

        // When
        for try await event in sut.execute(
            messages: [ChatMessage(role: .user, content: "Answer quickly")],
            model: "gpt-4",
            parameters: .default,
            toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: []), loopBudget: budget)
        ) {
            if case .budgetWarning(let message) = event { warnings.append(message) }
        }

        // Then
        XCTAssertTrue(warnings.isEmpty)
        XCTAssertEqual(repository.callCount, 2)
    }

    func test_runway_activeTimeWarning_emitsOnlyOnceAndQueuesNotice() async throws {
        // Given — a nearly spent active-time budget
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        let runway = AgentLoopRunway(budget: .standard, activeTime: .seconds(100), continuation: continuation)
        await runway.updateProgress(roundsUsed: 1, toolCallsUsed: 2)

        // When
        await runway.activeTimeWarning(remaining: .seconds(5))
        await runway.activeTimeWarning(remaining: .seconds(4))
        let pending = await runway.drainPendingWarnings()
        continuation.finish()
        var events: [AgentEvent] = []
        for try await event in stream { events.append(event) }

        // Then
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(events.count, 1)
        guard pending.count == 1, events.count == 1,
              case .budgetWarning(let message) = events[0] else {
            XCTFail("Expected a budget warning")
            return
        }
        XCTAssertEqual(message, pending[0])
        XCTAssertTrue(message.contains("minutes left: 1."), message)
        XCTAssertFalse(message.contains("1 minutes"))
    }

    // MARK: - Helpers

    private func toolCall(_ suffix: String) -> ToolCall {
        ToolCall(id: "call_\(suffix)", type: "function", function: ToolCallFunction(name: "noop", arguments: "{}"))
    }

    private func toolCalls(_ count: Int, prefix: String) -> [ToolCall] {
        (0..<count).map { toolCall("\(prefix)\($0)") }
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
///
/// Safety: `responses` never changes, and the recorded requests are only read or written inside `lock.withLock`.
final class ScriptedAgentRepository: ChatRepositoryProtocol, @unchecked Sendable {
    private let responses: [ChatCompletionResponse]
    private let lock = NSLock()
    private var recordedRequests: [[ChatMessage]] = []

    var requests: [[ChatMessage]] { lock.withLock { recordedRequests } }
    var callCount: Int { requests.count }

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
        let index = lock.withLock {
            recordedRequests.append(messages)
            return recordedRequests.count - 1
        }
        return responses[min(index, responses.count - 1)]
    }
}

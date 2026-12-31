//
//  AgentLoopRunwayTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How a runway notice reaches the model: inside the leading system message, within the context window, once per round.
@MainActor
final class AgentLoopRunwayTests: XCTestCase {
    // MARK: - Properties

    /// Three calls reach 75% of these four, so a batch of three queues one notice.
    private let runwayBudget = AgentLoopBudget(maxIterations: 50, maxToolCalls: 4, maxToolCallsPerIteration: 4)
    private let roomyBudget = AgentLoopBudget(maxIterations: 50, maxToolCalls: 100, maxToolCallsPerIteration: 4)

    // MARK: - Tests

    func test_execute_notice_joinsTheLeadingSystemMessageOfOneRequest() async throws {
        // Given — 75% of twelve rounds is reached in the ninth, 90% only in the eleventh
        let budget = AgentLoopBudget(maxIterations: 12, maxToolCalls: 100, maxToolCallsPerIteration: 4)
        let messages = [
            ChatMessage(role: .system, content: "Instructions"), ChatMessage(role: .user, content: "Research")
        ]

        // When
        let run = try await run(messages, rounds: Array(repeating: 1, count: 10), budget: budget)

        // Then
        XCTAssertEqual(run.warnings.count, 1)
        XCTAssertEqual(run.requests.count, 11)
        XCTAssertTrue(run.requests.allSatisfy { $0.filter { $0.role == .system }.count == 1 })
        let prompts = run.requests.compactMap { $0.first?.content }
        XCTAssertEqual(prompts[9], "Instructions\n\n" + (run.warnings.first ?? ""))
        XCTAssertEqual(prompts.filter { $0 == "Instructions" }.count, 10)
    }

    func test_execute_noticeWithoutRoomForOlderTurns_dropsThemToStayWithinTheWindow() async throws {
        // Given — a window that holds both turns, but not with a notice as well
        let messages = [
            ChatMessage(role: .system, content: "Instructions"),
            ChatMessage(role: .user, content: "Older"),
            ChatMessage(role: .assistant, content: String(repeating: "a", count: 300)),
            ChatMessage(role: .user, content: "Research")
        ]
        let window = try await tightWindow(for: messages)

        // When
        let control = try await run(messages, rounds: [3], budget: roomyBudget, window: window)
        let run = try await run(messages, rounds: [3], budget: runwayBudget, window: window)

        // Then
        XCTAssertTrue(control.requests[1].contains { $0.content == "Older" })
        XCTAssertEqual(run.requests[1].first?.content.contains("Agent loop runway"), true)
        XCTAssertFalse(run.requests[1].contains { $0.content == "Older" })
        let usable = ContextWindowBuilder().usableInputTokens(for: window)
        XCTAssertLessThanOrEqual(estimatedTokens(run.requests[1]), usable)
    }

    func test_execute_noticeThatDoesNotFitTheLatestTurn_isLeftOutInsteadOfFailingTheTurn() async throws {
        // Given
        let messages = [ChatMessage(role: .user, content: "Research")]
        let window = try await tightWindow(for: messages)

        // When
        let run = try await run(messages, rounds: [3], budget: runwayBudget, window: window)

        // Then
        XCTAssertEqual(run.warnings.count, 1)
        XCTAssertEqual(run.requests.count, 2)
        XCTAssertFalse(run.requests[1].contains { $0.role == .system })
    }

    func test_execute_noticeOnARequest_doesNotMakeItsToolRoundFold() async throws {
        // Given — a window that holds the second round with five tokens to spare, less than a notice
        let messages = [ChatMessage(role: .system, content: "Instructions"), ChatMessage(role: .user, content: "Go")]
        let arguments = "{\"note\":\"" + String(repeating: "a", count: 600) + "\"}"
        let unbounded = try await run(messages, rounds: [3, 1], budget: roomyBudget, arguments: arguments)
        var secondRound = unbounded.requests[2]
        secondRound[secondRound.count - 1].content = ""
        let window = (estimatedTokens(secondRound) + 5) * 10 / 9
        let compaction = MockCompactConversationUseCase()

        // When
        let run = try await run(
            messages, rounds: [3, 1], budget: runwayBudget, window: window, arguments: arguments, compaction: compaction
        )

        // Then
        XCTAssertEqual(run.requests.count, 3)
        XCTAssertEqual(run.requests[1].first?.content.contains("Agent loop runway"), true)
        XCTAssertEqual(run.requests[2].first?.content, "Instructions")
        XCTAssertEqual(compaction.callCount, 0)
    }

    func test_execute_roundCrossingBothThresholds_emitsOneNotice() async throws {
        // Given — one batch goes from nothing to above 90%
        let budget = AgentLoopBudget(maxIterations: 50, maxToolCalls: 11, maxToolCallsPerIteration: 10)

        // When
        let run = try await run([ChatMessage(role: .user, content: "Research")], rounds: [10], budget: budget)

        // Then
        XCTAssertEqual(run.warnings.count, 1)
    }

    func test_finishActiveTimeExhausted_explainsTheTimeoutAndEndsTheStream() async throws {
        // Given
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        let sut = AgentLoopRunway(budget: .standard, activeTime: .seconds(100), continuation: continuation)
        await sut.updateProgress(roundsUsed: 1, toolCallsUsed: 2)

        // When
        await sut.finishActiveTimeExhausted()
        continuation.yield(.token("late"))
        var events: [AgentEvent] = []
        var failure: Error?
        do {
            for try await event in stream { events.append(event) }
        } catch {
            failure = error
        }

        // Then
        XCTAssertEqual(failure as? AgentStreamError, .timedOut)
        XCTAssertEqual(events.count, 1)
        guard case .budgetExhausted(let message) = events.first else {
            return XCTFail("Expected an exhaustion explanation")
        }
        XCTAssertTrue(message.contains("active-time budget"))
        XCTAssertTrue(message.contains("2 tool calls"))
    }

    // MARK: - Helpers

    private func run(
        _ messages: [ChatMessage], rounds: [Int], budget: AgentLoopBudget, window: Int? = nil,
        arguments: String = "{}", compaction: MockCompactConversationUseCase? = nil
    ) async throws -> (warnings: [String], requests: [[ChatMessage]]) {
        let toolRounds = rounds.enumerated().map { round, count in
            response(toolCalls: (0..<count).map {
                ToolCall(id: "\(round)-\($0)", type: "function", function: .init(name: "noop", arguments: arguments))
            })
        }
        let repository = ScriptedAgentRepository(responses: toolRounds + [response()])
        var warnings: [String] = []
        let sut = AgentStreamUseCase(repository: repository, compactionUseCase: compaction, chunkDelay: .zero)
        for try await event in sut.execute(
            messages: messages, model: "gpt-4", parameters: .default, contextWindowTokens: window,
            toolContext: AgentToolContext(toolRegistry: ToolRegistry(tools: []), loopBudget: budget)
        ) {
            if case .budgetWarning(let message) = event { warnings.append(message) }
        }
        return (warnings, repository.requests)
    }

    /// The window that holds the request after a round of three calls with twenty tokens to spare, less than a notice.
    private func tightWindow(for messages: [ChatMessage]) async throws -> Int {
        let unbounded = try await run(messages, rounds: [3], budget: roomyBudget)
        return (estimatedTokens(unbounded.requests[1]) + 20) * 10 / 9
    }

    private func estimatedTokens(_ request: [ChatMessage]) -> Int {
        ContextWindowBuilder().estimatedInputTokens(
            messages: request.filter { $0.role != .system },
            systemPrompt: request.filter { $0.role == .system }.map(\.content).joined()
        )
    }

    private func response(toolCalls: [ToolCall]? = nil) -> ChatCompletionResponse {
        ChatCompletionResponse(id: "response", choices: [
            .init(message: .init(
                role: "assistant", content: toolCalls == nil ? "Done" : nil,
                reasoningContent: nil, images: nil, toolCalls: toolCalls
            ), finishReason: toolCalls == nil ? "stop" : "tool_calls")
        ], usage: nil)
    }
}

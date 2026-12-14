//
//  ChatMessageListStateTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatMessageListStateTests: XCTestCase {
    func test_init_agentTranscript_keepsRoundMessageAndExcludesToolPayloads() {
        // Given
        let user = ChatMessage(role: .user, content: "Question")
        let roundMessage = ChatMessage(
            role: .assistant,
            content: "",
            reasoningContent: "Checking",
            toolCalls: [makeCall(id: "call-1", name: "web_search")]
        )
        let tool = ChatMessage(
            role: .tool,
            content: String(repeating: "x", count: 100_000),
            toolCallId: "call-1",
            toolName: "web_search"
        )
        let answer = ChatMessage(role: .assistant, content: "Visible answer")
        let placeholder = ChatMessage(role: .assistant, content: "")
        let loadedState = ChatViewModel.LoadedState(
            messages: [user, roundMessage, tool, answer, placeholder],
            isStreaming: true
        )

        // When
        let state = ChatMessageListState(loadedState: loadedState)

        // Then
        XCTAssertEqual(state.messages.map(\.id), [user.id, roundMessage.id, answer.id, placeholder.id])
        XCTAssertFalse(state.messages.contains { $0.role == .tool })
        XCTAssertEqual(state.agentRounds[roundMessage.id]?.roundIndex, 1)
        XCTAssertEqual(state.agentRounds[roundMessage.id]?.reasoning, "Checking")
        XCTAssertEqual(state.agentRounds[roundMessage.id]?.toolCalls.map(\.result), [tool.content])
        XCTAssertNil(state.liveAgentRound)
    }

    func test_init_agentTranscript_matchesResultsByCallIdAndNumbersRoundsPerTurn() {
        // Given
        let firstUser = ChatMessage(role: .user, content: "First")
        let firstRound = ChatMessage(role: .assistant, content: "", toolCalls: [
            makeCall(id: "call-a", name: "get_current_datetime"),
            makeCall(id: "call-b", name: "save_memory")
        ])
        let resultB = ChatMessage(role: .tool, content: "Result B", toolCallId: "call-b", toolName: "save_memory")
        let resultA = ChatMessage(
            role: .tool, content: "Result A", toolCallId: "call-a", toolName: "get_current_datetime"
        )
        let firstAnswer = ChatMessage(role: .assistant, content: "First answer")
        let secondUser = ChatMessage(role: .user, content: "Second")
        let secondRound = ChatMessage(
            role: .assistant, content: "", toolCalls: [makeCall(id: "call-c", name: "web_search")]
        )
        let resultC = ChatMessage(role: .tool, content: "Result C", toolCallId: "call-c", toolName: "web_search")
        let secondAnswer = ChatMessage(role: .assistant, content: "Second answer")
        let loadedState = ChatViewModel.LoadedState(messages: [
            firstUser, firstRound, resultB, resultA, firstAnswer, secondUser, secondRound, resultC, secondAnswer
        ])

        // When
        let state = ChatMessageListState(loadedState: loadedState)

        // Then
        let first = state.agentRounds[firstRound.id]
        XCTAssertEqual(first?.toolCalls.map(\.id), ["call-a", "call-b"])
        XCTAssertEqual(first?.toolCalls.map(\.result), ["Result A", "Result B"])
        XCTAssertEqual(first?.toolCalls.map(\.outcome), [.completed, .completed])
        XCTAssertEqual(state.agentRounds[secondRound.id]?.roundIndex, 1)
        XCTAssertEqual(first?.toolCalls.map(\.displayName), ["Current Date and Time", "Save Memory"])
        XCTAssertNil(state.agentRounds[firstAnswer.id])
    }

    func test_init_liveToolCalls_buildsLiveRoundAfterPersistedRounds() {
        // Given
        let user = ChatMessage(role: .user, content: "Question")
        let persistedRound = ChatMessage(
            role: .assistant, content: "", toolCalls: [makeCall(id: "call-1", name: "web_search")]
        )
        let result = ChatMessage(role: .tool, content: "Done", toolCallId: "call-1", toolName: "web_search")
        let streaming = ChatMessage(role: .assistant, content: "")
        let running = makeCall(id: "call-2", name: "get_current_datetime")
        let finished = makeCall(id: "call-3", name: "save_memory")
        let usage = TokenUsage(promptTokens: 50, completionTokens: 5, totalTokens: 55)
        let loadedState = ChatViewModel.LoadedState(
            messages: [user, persistedRound, result, streaming],
            isStreaming: true,
            liveAgentToolCalls: [
                AgentLiveToolCall(toolCall: running),
                AgentLiveToolCall(toolCall: finished, result: "Saved")
            ],
            pendingAgentRoundUsage: usage,
            showAgentDebugDetails: true
        )

        // When
        let state = ChatMessageListState(loadedState: loadedState)

        // Then
        XCTAssertEqual(state.liveAgentRound?.roundIndex, 2)
        XCTAssertEqual(state.liveAgentRound?.toolCalls.map(\.outcome), [.running, .completed])
        XCTAssertEqual(state.liveAgentRound?.toolCalls.map(\.result), [nil, "Saved"])
        XCTAssertEqual(state.liveAgentRound?.usage, usage)
        XCTAssertTrue(state.liveAgentRound?.showsDebugDetails == true)
        XCTAssertEqual(state.agentRounds.count, 1)
    }

    func test_init_emptyAssistantWithoutToolCalls_staysHiddenWhenIdle() {
        // Given
        let user = ChatMessage(role: .user, content: "Question")
        let empty = ChatMessage(role: .assistant, content: "")
        let loadedState = ChatViewModel.LoadedState(messages: [user, empty])

        // When
        let state = ChatMessageListState(loadedState: loadedState)

        // Then
        XCTAssertEqual(state.messages.map(\.id), [user.id])
        XCTAssertTrue(state.agentRounds.isEmpty)
        XCTAssertNil(state.liveAgentRound)
    }

    // MARK: - Private

    private func makeCall(id: String, name: String) -> ToolCall {
        ToolCall(id: id, type: "function", function: ToolCallFunction(name: name, arguments: "{}"))
    }
}

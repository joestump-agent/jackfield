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

    func test_items_roundsReplaceTheirMessages_andAdjacentActivityRowsUseRowSpacing() {
        // Given
        let user = ChatMessage(role: .user, content: "Question")
        let firstRound = ChatMessage(role: .assistant, content: "", toolCalls: [makeCall(id: "a", name: "web_search")])
        let secondRound = ChatMessage(role: .assistant, content: "", toolCalls: [makeCall(id: "b", name: "web_search")])
        let answer = ChatMessage(role: .assistant, content: "Answer", reasoningContent: "Summing up")

        // When
        let items = ChatMessageListState.items(
            messages: [user, firstRound, secondRound, answer],
            rounds: [firstRound.id: makeRound(index: 1), secondRound.id: makeRound(index: 2)],
            liveRound: nil,
            isStreaming: false
        )

        // Then
        XCTAssertEqual(items.map(\.id), [user, firstRound, secondRound, answer].map(\.id.uuidString))
        XCTAssertEqual(items.map(\.kind), ["message", "round", "round", "message"])
        XCTAssertEqual(
            ChatTranscriptItem.spacing(for: items),
            [0, ChatTranscriptLayout.messageSpacing, AgentActivityLayout.rowSpacing, AgentActivityLayout.rowSpacing]
        )
    }

    func test_items_answerWithoutThinking_keepsMessageSpacingAfterRound() {
        // Given
        let user = ChatMessage(role: .user, content: "Question")
        let round = ChatMessage(role: .assistant, content: "", toolCalls: [makeCall(id: "a", name: "web_search")])
        let answer = ChatMessage(role: .assistant, content: "Answer")
        let nextUser = ChatMessage(role: .user, content: "Follow-up", reasoningContent: nil)

        // When
        let items = ChatMessageListState.items(
            messages: [user, round, answer, nextUser],
            rounds: [round.id: makeRound(index: 1)],
            liveRound: nil,
            isStreaming: false
        )

        // Then
        let messageSpacing = ChatTranscriptLayout.messageSpacing
        XCTAssertEqual(ChatTranscriptItem.spacing(for: items), [0, messageSpacing, messageSpacing, messageSpacing])
    }

    func test_items_liveRound_comesBeforeTheStreamingReply_andJoinsPreviousRoundAndItsThinking() {
        // Given
        let user = ChatMessage(role: .user, content: "Question")
        let round = ChatMessage(role: .assistant, content: "", toolCalls: [makeCall(id: "a", name: "web_search")])
        let streaming = ChatMessage(role: .assistant, content: "", reasoningContent: "Still thinking")

        // When
        let items = ChatMessageListState.items(
            messages: [user, round, streaming],
            rounds: [round.id: makeRound(index: 1)],
            liveRound: makeRound(index: 2),
            isStreaming: true
        )

        // Then
        XCTAssertEqual(items.map(\.kind), ["message", "round", "round", "message"])
        XCTAssertEqual(items[2].id, "\(streaming.id.uuidString)/live-round")
        XCTAssertEqual(
            ChatTranscriptItem.spacing(for: items),
            [0, ChatTranscriptLayout.messageSpacing, AgentActivityLayout.rowSpacing, AgentActivityLayout.rowSpacing]
        )
    }

    func test_items_liveRound_isLeftOutOnceTheReplyStoppedStreaming() {
        // Given
        let user = ChatMessage(role: .user, content: "Question")
        let reply = ChatMessage(role: .assistant, content: "Answer")

        // When
        let items = ChatMessageListState.items(
            messages: [user, reply],
            rounds: [:],
            liveRound: makeRound(index: 1),
            isStreaming: false
        )

        // Then
        XCTAssertEqual(items.map(\.kind), ["message", "message"])
    }

    func test_items_emptyAssistantMessage_rendersOnlyWhileStreaming() {
        // Given
        let user = ChatMessage(role: .user, content: "Question")
        let placeholder = ChatMessage(role: .assistant, content: "")

        // When
        let streaming = ChatMessageListState.items(
            messages: [user, placeholder], rounds: [:], liveRound: nil, isStreaming: true
        )
        let settled = ChatMessageListState.items(
            messages: [user, placeholder], rounds: [:], liveRound: nil, isStreaming: false
        )

        // Then
        XCTAssertEqual(streaming.count, 2)
        XCTAssertEqual(settled.map(\.id), [user.id.uuidString])
    }

    private func makeRound(index: Int) -> AgentRoundCardState {
        AgentRoundCardState(roundIndex: index, reasoning: nil, usage: nil, toolCalls: [], showsDebugDetails: false)
    }

    private func makeCall(id: String, name: String) -> ToolCall {
        ToolCall(id: id, type: "function", function: ToolCallFunction(name: name, arguments: "{}"))
    }
}

private extension ChatTranscriptItem {
    var kind: String {
        switch self {
        case .message: "message"
        case .round: "round"
        case .thinking: "thinking"
        case .notice: "notice"
        }
    }
}

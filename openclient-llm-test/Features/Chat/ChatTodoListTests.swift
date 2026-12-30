//
//  ChatTodoListTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Which checklist is pinned above the composer, given a chat's transcript.
@MainActor
final class ChatTodoListTests: XCTestCase {
    // MARK: - Tests — Model chat

    func test_current_withoutTodosCall_isNil() {
        let messages = [ChatMessage(role: .user, content: "Hi"), ChatMessage(role: .assistant, content: "Hello")]

        XCTAssertNil(ChatTodoList.current(messages: messages, liveCalls: []))
    }

    func test_current_withSeveralCalls_usesTheLatest() {
        let messages = round("1", todos(.inProgress, .pending)) + round("2", todos(.completed, .inProgress))

        let list = ChatTodoList.current(messages: messages, liveCalls: [])

        XCTAssertEqual(list?.items.map(\.status), [.completed, .inProgress])
        XCTAssertEqual(list?.completedCount, 1)
        XCTAssertEqual(list?.currentItem?.content, "Task 2")
    }

    func test_current_withSeveralCallsInOneRound_usesTheLast() {
        let messages = [
            ChatMessage(role: .assistant, content: "", toolCalls: [
                call("1", todos(.pending)), call("2", todos(.inProgress))
            ]),
            result("1", "Task list updated."),
            result("2", "Task list updated.")
        ]

        let list = ChatTodoList.current(messages: messages, liveCalls: [])

        XCTAssertEqual(list?.items.map(\.status), [.inProgress])
    }

    func test_current_withCompletedLiveCall_prefersItOverThePersistedOne() {
        let live = AgentLiveToolCall(toolCall: call("2", todos(.completed, .inProgress)), result: "Task list updated.")

        let list = ChatTodoList.current(messages: round("1", todos(.inProgress, .pending)), liveCalls: [live])

        XCTAssertEqual(list?.items.map(\.status), [.completed, .inProgress])
    }

    func test_current_withRunningLiveCall_keepsThePersistedOne() {
        let live = AgentLiveToolCall(toolCall: call("2", todos(.completed, .inProgress)), result: nil)

        let list = ChatTodoList.current(messages: round("1", todos(.inProgress, .pending)), liveCalls: [live])

        XCTAssertEqual(list?.items.map(\.status), [.inProgress, .pending])
    }

    func test_current_withRefusedCall_keepsTheListBeforeIt() {
        let messages = round("1", todos(.inProgress, .pending))
            + round("2", todos(.inProgress, .inProgress), result: "Error executing todos: too many in progress")

        let list = ChatTodoList.current(messages: messages, liveCalls: [])

        XCTAssertEqual(list?.items.map(\.status), [.inProgress, .pending])
    }

    func test_current_withEmptyList_clearsTheOneBeforeIt() {
        let messages = round("1", todos(.inProgress)) + round("2", todos(), result: "Task list cleared.")

        XCTAssertNil(ChatTodoList.current(messages: messages, liveCalls: []))
    }

    func test_current_unfinishedList_staysAcrossTurns() {
        let messages = round("1", todos(.completed, .pending)) + [ChatMessage(role: .user, content: "Go on")]

        let list = ChatTodoList.current(messages: messages, liveCalls: [])

        XCTAssertEqual(list?.currentItem?.content, "Task 2")
    }

    func test_current_finishedList_goesWithTheNextUserMessage() {
        let messages = round("1", todos(.completed, .completed)) + [ChatMessage(role: .assistant, content: "Done")]

        XCTAssertEqual(ChatTodoList.current(messages: messages, liveCalls: [])?.isComplete, true)
        XCTAssertNil(ChatTodoList.current(
            messages: messages + [ChatMessage(role: .user, content: "Thanks")], liveCalls: []
        ))
    }

    // MARK: - Tests — Agent chat

    func test_current_ofAgentChat_usesTheLatestAnsweredCall() {
        let blocks: [AgentChatBlock] = [
            .userMessage(id: "u", text: "Plan it", sentAt: Date()),
            toolBlock("1", todos(.inProgress, .pending), response: #"{"result":"ok"}"#),
            toolBlock("2", todos(.completed, .inProgress), response: #"{"result":"ok"}"#),
            toolBlock("3", todos(.completed, .completed), response: nil)
        ]

        XCTAssertEqual(ChatTodoList.current(blocks: blocks)?.items.map(\.status), [.completed, .inProgress])
    }

    func test_current_ofAgentChat_withUnreadableAcceptedList_showsNoStaleOne() {
        let blocks: [AgentChatBlock] = [
            toolBlock("1", todos(.inProgress), response: #"{"result":"ok"}"#),
            toolBlock("2", #"{"items":["a"]}"#, response: #"{"result":"ok"}"#)
        ]

        XCTAssertNil(ChatTodoList.current(blocks: blocks))
    }

    func test_current_ofAgentChat_finishedList_goesWithTheNextUserMessage() {
        let finished = toolBlock("1", todos(.completed), response: #"{"result":"ok"}"#)

        XCTAssertNotNil(ChatTodoList.current(blocks: [finished]))
        XCTAssertNil(ChatTodoList.current(blocks: [finished, .userMessage(id: "u", text: "Thanks", sentAt: Date())]))
    }
}

// MARK: - Helpers

private extension ChatTodoListTests {
    func todos(_ statuses: TodoStatus...) -> String {
        let items = statuses.enumerated().map { index, status in
            #"{"content":"Task \#(index + 1)","status":"\#(status.rawValue)"}"#
        }
        return #"{"todos":[\#(items.joined(separator: ","))]}"#
    }

    func call(_ id: String, _ arguments: String) -> ToolCall {
        ToolCall(id: id, type: "function", function: ToolCallFunction(name: "todos", arguments: arguments))
    }

    func result(_ id: String, _ text: String) -> ChatMessage {
        ChatMessage(role: .tool, content: text, toolCallId: id, toolName: "todos")
    }

    func round(_ id: String, _ arguments: String, result text: String = "Task list updated.") -> [ChatMessage] {
        [ChatMessage(role: .assistant, content: "", toolCalls: [call(id, arguments)]), result(id, text)]
    }

    func toolBlock(_ id: String, _ arguments: String, response: String?) -> AgentChatBlock {
        .tool(AgentChatToolRow(id: id, activity: AgentToolActivity(
            id: id, callID: id, name: "todos", arguments: arguments, response: response
        )))
    }
}

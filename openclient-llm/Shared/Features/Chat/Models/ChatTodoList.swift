//
//  ChatTodoList.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The checklist an agent is working through now, as the panel pinned above the composer shows it.
///
/// Every `todos` call replaces the whole checklist, so the current one is what the latest accepted call carries. It is
/// read from the transcript rather than stored, so a reopened chat shows it again and a response that is regenerated
/// takes its checklist with it.
struct ChatTodoList: Equatable {
    // MARK: - Properties

    let items: [TodoChecklistItem]

    var completedCount: Int { items.count { $0.status == .completed } }

    var isComplete: Bool { completedCount == items.count }

    /// The position of the item the agent is on: the one in progress, else the first one still to do.
    var currentIndex: Int? {
        items.firstIndex { $0.status == .inProgress } ?? items.firstIndex { $0.status == .pending }
    }

    var currentItem: TodoChecklistItem? { currentIndex.map { items[$0] } }

    // MARK: - Build

    /// The current checklist of a model chat: its persisted messages, then the calls of the round executing now.
    static func current(
        messages: [ChatMessage],
        liveCalls: [AgentLiveToolCall],
        callStates: AgentToolCallStateCache = AgentToolCallStateCache()
    ) -> ChatTodoList? {
        for call in liveCalls.reversed() where isTodosCall(call.toolCall.function.name) {
            let source = AgentToolCallState.Source(call.toolCall, result: call.result, mcpTools: [:])
            if let update = update(from: callStates.state(for: source)) { return update.list }
        }

        var userSpokeSince = false
        // Tool messages follow the message that made the calls, so walking back meets the results first.
        var results: [String: String] = [:]
        for message in messages.reversed() {
            switch message.role {
            case .user:
                userSpokeSince = true
            case .tool:
                if let toolCallId = message.toolCallId { results[toolCallId] = message.content }
            case .assistant:
                for toolCall in (message.toolCalls ?? []).reversed() where isTodosCall(toolCall.function.name) {
                    let source = AgentToolCallState.Source(toolCall, result: results[toolCall.id], mcpTools: [:])
                    if let update = update(from: callStates.state(for: source)) {
                        return update.visibleList(userSpokeSince: userSpokeSince)
                    }
                }
                results = [:]
            case .system:
                break
            }
        }
        return nil
    }

    /// The current checklist of an agent chat, whose agent runs its own `todos` tool.
    static func current(
        blocks: [AgentChatBlock],
        callStates: AgentToolCallStateCache = AgentToolCallStateCache()
    ) -> ChatTodoList? {
        var userSpokeSince = false
        for block in blocks.reversed() {
            switch block {
            case .userMessage:
                userSpokeSince = true
            case .tool(let row):
                guard isTodosCall(row.activity.name) else { continue }
                if let update = update(from: callStates.state(for: row.callSource)) {
                    return update.visibleList(userSpokeSince: userSpokeSince)
                }
            case .agentText, .thought, .a2ui, .notice:
                break
            }
        }
        return nil
    }

    // MARK: - Private

    /// What an accepted `todos` call left the checklist as; `list` is `nil` once the call cleared it.
    private struct Update {
        let list: ChatTodoList?

        /// A finished checklist stays up for the rest of its turn and goes once the user moves on. An unfinished one
        /// stays across turns.
        func visibleList(userSpokeSince: Bool) -> ChatTodoList? {
            guard let list, !(list.isComplete && userSpokeSince) else { return nil }
            return list
        }
    }

    private static func isTodosCall(_ toolName: String) -> Bool {
        BuiltInTool(rawValue: toolName) == .todos
    }

    /// The update a `todos` call made, or `nil` for one still running, refused, or denied, which leaves the checklist
    /// before it in place.
    private static func update(from call: AgentToolCallState) -> Update? {
        guard call.outcome == .completed else { return nil }
        // An agent's own tool may accept a list this app cannot read. Showing the one before it would be wrong.
        return Update(list: call.todosChecklist.map(ChatTodoList.init))
    }
}

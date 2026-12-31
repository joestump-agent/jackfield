//
//  A2AToolTaskLedger.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AToolTaskLedger

/// Which saved agent runs each task a chat's `call_a2a_agent` started. The status and cancel tools
/// take a task id and no agent, so this is how they reach that one agent instead of trying the
/// task id, with the user's credentials, on every saved agent.
nonisolated final class A2AToolTaskLedger: Sendable {
    struct Entry: Equatable, Sendable {
        let agentID: String
        let contextID: String?
        /// Whether the user let the call that started the task through in this chat session. An
        /// entry read back from a transcript does not carry that decision.
        let isAllowed: Bool
    }

    private struct State {
        var tasks: [String: Entry] = [:]
        var contexts: [String: Entry] = [:]
    }

    private let state = LockedBox(State())

    /// Remembers the task and context a call to an agent answered with.
    func note(_ result: A2AToolResult, agentID: String) {
        let entry = Entry(agentID: agentID, contextID: result.contextId, isAllowed: true)
        state.withValue { state in
            if !result.taskId.isEmpty { state.tasks[result.taskId] = entry }
            if let contextID = result.contextId { state.contexts[contextID] = entry }
        }
    }

    /// Restores the tasks of the calls a chat's transcript records, so a task can still be followed
    /// after the chat was reopened. A task already known keeps its entry. The transcript holds what
    /// the agent loop left of a long result, so only the ids it starts with are read.
    func restore(from messages: [ChatMessage]) {
        var agentByCall: [String: String] = [:]
        for message in messages {
            for call in message.toolCalls ?? [] where call.function.name == A2AToolName.callAgent.rawValue {
                let input = try? JSONDecoder().decode(
                    A2ACallAgentInput.self, from: Data(call.function.arguments.utf8)
                )
                agentByCall[call.id] = input?.agentId
            }
            guard message.role == .tool, let callID = message.toolCallId, let agentID = agentByCall[callID]
            else { continue }
            let ids = A2AToolPayload.leadingIDs(in: message.content)
            let entry = Entry(agentID: agentID, contextID: ids.contextID, isAllowed: false)
            state.withValue { state in
                if let taskID = ids.taskID, !taskID.isEmpty, state.tasks[taskID] == nil {
                    state.tasks[taskID] = entry
                }
                if let contextID = ids.contextID, state.contexts[contextID] == nil {
                    state.contexts[contextID] = entry
                }
            }
        }
    }

    /// The entry for a task, or for the context it runs in when the task itself is not known.
    func entry(for input: A2ATaskInput) -> Entry? {
        state.withValue { state in
            state.tasks[input.taskId] ?? input.contextId.flatMap { state.contexts[$0] }
        }
    }
}

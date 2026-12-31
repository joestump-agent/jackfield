//
//  A2AToolTurn.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AToolTurn

/// One message sent to an agent for a tool call, and the wait for what comes back.
nonisolated struct A2AToolTurn: Sendable {
    /// The longest wait a call may ask for. The value is the model's, so it is bounded.
    static let maximumTimeoutSeconds = 24 * 60 * 60

    let repository: any A2ARepository
    let wait: A2AToolWaitMode
    let timeoutSeconds: Int?

    /// Sends the message and answers with the turn's result. A wait that runs past
    /// `timeoutSeconds` answers with a timeout and what the agent said until then; the agent's task
    /// goes on, and a status call can read it.
    func run(_ message: A2AMessage) async throws -> A2AToolResult {
        let request = A2ASendRequest(message)
        guard let timeoutSeconds else { return try await result(of: request, notingIn: nil) }
        let seconds = min(timeoutSeconds, Self.maximumTimeoutSeconds)
        let events = LockedBox<[A2ATurnEvent]>([])
        return try await withThrowingTaskGroup(of: A2AToolResult?.self) { group in
            group.addTask { try await result(of: request, notingIn: events) }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                return nil
            }
            defer { group.cancelAll() }
            if let first = try await group.next(), let result = first { return result }
            return A2AToolResult.timedOut(after: events.withValue { $0 })
        }
    }

    // MARK: - Private

    private func result(
        of request: A2ASendRequest, notingIn box: LockedBox<[A2ATurnEvent]>?
    ) async throws -> A2AToolResult {
        switch wait {
        case .returnValue:
            var request = request
            request.configuration.returnImmediately = true
            return switch try await repository.sendMessage(request) {
            case .task(let task): A2AToolResult(task: task)
            case .message(let message): A2AToolResult.fold([.message(message), .finished(.completed)])
            }
        case .stream:
            let stream = try await repository.startTurn(request)
            return try await withTaskCancellationHandler {
                var events: [A2ATurnEvent] = []
                for await event in stream.events {
                    events.append(event)
                    box?.withValue { $0.append(event) }
                }
                try Task.checkCancellation()
                return A2AToolResult.fold(events)
            } onCancel: {
                stream.cancel()
            }
        }
    }
}

// MARK: - A2AToolPayload

/// Encodes a contract payload as the JSON text a tool answers with.
nonisolated enum A2AToolPayload {
    /// What every result starts with, so that `leadingIDs(in:)` finds it in a shortened one.
    private struct Head: Encodable {
        let taskId: String
        let contextId: String?
        let state: A2AToolTaskState
    }

    private struct Outcome: Encodable {
        let inputRequired: A2AToolInputRequired?
        let openInAgentChat: Bool
        let error: A2AToolErrorInfo?
    }

    static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(bytes: try encoder.encode(value), encoding: .utf8) ?? ""
    }

    /// A turn's result with what the model needs to act on first: the agent loop cuts a long tool
    /// result at its end, which must cost artifact content and not the ids or the state.
    static func encode(_ result: A2AToolResult) throws -> String {
        let head = Head(taskId: result.taskId, contextId: result.contextId, state: result.state)
        let outcome = Outcome(
            inputRequired: result.inputRequired, openInAgentChat: result.openInAgentChat, error: result.error
        )
        let objects = [
            try encode(head),
            try encode(outcome),
            try encode(result.finalResponse.map { ["finalResponse": $0] } ?? [:]),
            try encode(["artifacts": result.artifacts]),
            try encode(["a2uiSurfaces": result.a2uiSurfaces])
        ]
        let members = objects.map { $0.dropFirst().dropLast() }.filter { !$0.isEmpty }
        return "{" + members.joined(separator: ",") + "}"
    }

    /// The task and context ids a result starts with, read from a result whose end may have been
    /// cut off. Everything after the head can quote the agent, so reading stops at the first
    /// member that is not a whole string of the head, and an id cut in the middle is not one.
    static func leadingIDs(in text: String) -> (taskID: String?, contextID: String?) {
        var ids: (taskID: String?, contextID: String?) = (nil, nil)
        var rest = text.utf8[...]
        guard rest.popFirst() == UInt8(ascii: "{") else { return ids }
        repeat {
            guard let key = popString(from: &rest), rest.popFirst() == UInt8(ascii: ":"),
                  let value = popString(from: &rest) else { return ids }
            switch key {
            case "contextId" where ids.contextID == nil: ids.contextID = value
            case "taskId" where ids.taskID == nil: ids.taskID = value
            case "state": break
            default: return ids
            }
        } while rest.popFirst() == UInt8(ascii: ",")
        return ids
    }

    /// Takes the whole JSON string that `rest` starts with, or nothing when there is none.
    private static func popString(from rest: inout Substring.UTF8View) -> String? {
        guard rest.first == UInt8(ascii: "\"") else { return nil }
        var index = rest.index(after: rest.startIndex)
        while index < rest.endIndex, rest[index] != UInt8(ascii: "\"") {
            if rest[index] == UInt8(ascii: "\\") {
                index = rest.index(after: index)
                guard index < rest.endIndex else { return nil }
            }
            index = rest.index(after: index)
        }
        guard index < rest.endIndex else { return nil }
        let token = Data(rest[...index])
        rest = rest[rest.index(after: index)...]
        return try? JSONDecoder().decode(String.self, from: token)
    }
}

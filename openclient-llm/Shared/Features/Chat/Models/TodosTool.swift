//
//  TodosTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Todo status

/// The state of one checklist item, as the agent reports it.
nonisolated enum TodoStatus: String, Codable, Sendable, CaseIterable {
    case pending
    case inProgress = "in_progress"
    case completed

    /// SF Symbol the activity feed shows beside the item.
    var symbolName: String {
        switch self {
        case .pending: "square"
        case .inProgress: "circle.lefthalf.filled"
        case .completed: "checkmark.square.fill"
        }
    }

    /// The status the tool result states for the item.
    var resultLabel: String {
        switch self {
        case .pending: String(localized: "pending")
        case .inProgress: String(localized: "in progress")
        case .completed: String(localized: "completed")
        }
    }
}

// MARK: - Checklist item

/// One item of the task checklist a `todos` call carries.
nonisolated struct TodoChecklistItem: Codable, Sendable, Equatable {
    let content: String
    let status: TodoStatus
}

// MARK: - Arguments

nonisolated struct TodosArguments: Decodable, Sendable {
    let todos: [TodoChecklistItem]?
}

// MARK: - TodosToolError

nonisolated enum TodosToolError: LocalizedError, Equatable {
    case invalidArguments
    case missingTodos
    case emptyContent
    case contentTooLong(limit: Int)
    case tooManyItems(limit: Int)
    case multipleInProgress

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            String(localized: "todos needs a JSON object with a todos array.")
        case .missingTodos:
            String(localized: "todos needs a todos array. Pass an empty array to clear the list.")
        case .emptyContent:
            String(localized: "Every todo needs a nonblank content string.")
        case .contentTooLong(let limit):
            String(localized: "Each todo content must be at most \(limit) characters.")
        case .tooManyItems(let limit):
            String(localized: "At most \(limit) todos can be listed at once. Drop finished ones first.")
        case .multipleInProgress:
            String(localized: "Keep at most one todo in_progress at a time.")
        }
    }
}

// MARK: - TodosTool

/// Lets the agent keep a task checklist for multi-step work. Each call replaces the whole
/// checklist, so the stored arguments and the persisted result carry the current list; the
/// activity feed renders it as a checklist row.
struct TodosTool: ChatToolProtocol {
    // MARK: - Properties

    nonisolated static let name = "todos"
    nonisolated static let maximumItems = 20
    nonisolated static let maximumContentLength = 200

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: Self.name,
                description: "Records the task checklist for multi-step work and updates it as you make progress. "
                    + "Each call replaces the whole list.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "todos": ToolParameterProperty(
                            type: "array",
                            description: "The full checklist, in the order the work happens. "
                                + "Pass an empty array to clear it.",
                            items: ToolParameterProperty(
                                type: "object",
                                description: "One task.",
                                properties: [
                                    "content": ToolParameterProperty(
                                        type: "string",
                                        description: "What needs to be done, in the user's language."
                                    ),
                                    "status": ToolParameterProperty(
                                        type: "string",
                                        description: "Where the task stands.",
                                        enum: ["pending", "in_progress", "completed"]
                                    )
                                ],
                                required: ["content", "status"]
                            )
                        )
                    ],
                    required: ["todos"]
                )
            )
        )
    }

    // MARK: - Execute

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let todos = try Self.items(from: arguments)
        guard !todos.isEmpty else {
            return ToolExecutionResult(text: String(localized: "Task list cleared."))
        }
        let completed = todos.filter { $0.status == .completed }.count
        var lines = [String(localized: "Task list updated. \(completed) of \(todos.count) complete.")]
        for (index, todo) in todos.enumerated() {
            lines.append("\(index + 1). [\(todo.status.resultLabel)] \(todo.content)")
        }
        return ToolExecutionResult(text: lines.joined(separator: "\n"))
    }

    // MARK: - Private

    /// Validates the arguments and returns the checklist they carry.
    static func items(from arguments: String) throws -> [TodoChecklistItem] {
        guard let data = arguments.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(TodosArguments.self, from: data) else {
            throw TodosToolError.invalidArguments
        }
        guard let todos = decoded.todos else { throw TodosToolError.missingTodos }
        guard !todos.isEmpty else { return [] }
        guard todos.count <= maximumItems else { throw TodosToolError.tooManyItems(limit: maximumItems) }
        var items: [TodoChecklistItem] = []
        items.reserveCapacity(todos.count)
        for todo in todos {
            let content = todo.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { throw TodosToolError.emptyContent }
            guard content.count <= maximumContentLength else {
                throw TodosToolError.contentTooLong(limit: maximumContentLength)
            }
            items.append(TodoChecklistItem(content: content, status: todo.status))
        }
        guard items.filter({ $0.status == .inProgress }).count <= 1 else {
            throw TodosToolError.multipleInProgress
        }
        return items
    }
}

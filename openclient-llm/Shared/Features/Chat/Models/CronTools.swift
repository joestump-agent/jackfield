//
//  CronTools.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

enum CronToolError: LocalizedError {
    case missingSchedule
    case ambiguousSchedule
    case emptyPrompt
    case promptTooLong(limit: Int)
    case invalidFireAt(String)
    case invalidConversationID(String)
    case invalidTaskID(String)
    case tooManyTasks(limit: Int)
    case invalidCron(expression: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .missingSchedule:
            String(localized: "Pass exactly one of fire_at or cron.")
        case .ambiguousSchedule:
            String(localized: "Pass only one of fire_at or cron, not both.")
        case .emptyPrompt:
            String(localized: "prompt must not be empty.")
        case .promptTooLong(let limit):
            String(localized: "prompt must be at most \(limit) characters.")
        case .invalidFireAt(let value):
            String(localized: "fire_at '\(value)' is not a valid ISO 8601 date-time.")
        case .invalidConversationID(let value):
            String(localized: "conversation_id '\(value)' is not a valid UUID.")
        case .invalidTaskID(let value):
            String(localized: "task_id '\(value)' is not a valid UUID.")
        case .tooManyTasks(let limit):
            String(localized: "At most \(limit) tasks can be scheduled. Delete one with cron_delete first.")
        case .invalidCron(let expression, let reason):
            String(localized: "cron '\(expression)' is invalid: \(reason)")
        }
    }
}

// MARK: - Argument decoding

nonisolated struct CronCreateArguments: Decodable, Sendable {
    let prompt: String?
    let fireAt: String?
    let cron: String?
    let conversationID: String?

    enum CodingKeys: String, CodingKey {
        case prompt, cron
        case fireAt = "fire_at"
        case conversationID = "conversation_id"
    }
}

nonisolated struct CronDeleteArguments: Decodable, Sendable {
    let taskID: String?

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
    }
}

// MARK: - Shared formatting

enum CronToolFormatting {
    nonisolated static let maximumPromptLength = 8_000
    nonisolated static let maximumListedTasks = 50
    nonisolated static let promptPreviewLength = 160

    nonisolated static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    nonisolated static func preview(_ text: String, limit: Int = promptPreviewLength) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.count > limit ? String(collapsed.prefix(limit)) + "…" : collapsed
    }

    /// Accepts ISO 8601 with a zone, or a local wall-clock time without one.
    nonisolated static func fireDate(from value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let zoned = ISO8601DateFormatter()
        zoned.formatOptions = [.withInternetDateTime]
        if let date = zoned.date(from: trimmed) { return date }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = .current
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            local.dateFormat = format
            if let date = local.date(from: trimmed) { return date }
        }
        return nil
    }
}

// MARK: - CronCreateTool

struct CronCreateTool: ChatToolProtocol {
    nonisolated static let name = "cron_create"

    private let store: ScheduledTaskStore
    private let defaultConversationID: UUID?
    private let now: @Sendable () -> Date

    init(
        store: ScheduledTaskStore = .shared,
        defaultConversationID: UUID? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.defaultConversationID = defaultConversationID
        self.now = now
    }

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: Self.name,
                description: "Schedules a prompt for the assistant to run later, once or on a recurring schedule. "
                    + "Pass exactly one of fire_at (one run) or cron (recurring).",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "prompt": ToolParameterProperty(
                            type: "string",
                            description: "What the assistant should do when the task runs, in the user's language."
                        ),
                        "fire_at": ToolParameterProperty(
                            type: "string",
                            description: "ISO 8601 date-time for a single run, e.g. '2026-12-24T09:00'. "
                                + "Without a time zone it uses the device's. Call get_current_datetime first."
                        ),
                        "cron": ToolParameterProperty(
                            type: "string",
                            description: "Five-field cron expression for recurring runs: minute hour day-of-month "
                                + "month day-of-week. Supports *, values, ranges, lists, and steps; "
                                + "day-of-week 0 and 7 are Sunday. Example: '0 9 * * 1-5'."
                        ),
                        "conversation_id": ToolParameterProperty(
                            type: "string",
                            description: "UUID of a saved chat to run in, from list_conversations. "
                                + "Omit to run in the current chat."
                        )
                    ],
                    required: ["prompt"]
                )
            )
        )
    }

    func validateForAuthorization(arguments: String) throws {
        _ = try request(from: arguments)
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        let request = try request(from: arguments)
        let tasks = try await store.tasks()
        guard tasks.count < ScheduledTaskStore.maximumTasks else {
            throw CronToolError.tooManyTasks(limit: ScheduledTaskStore.maximumTasks)
        }
        let next = request.task.nextRunDate(at: now())
        guard let next else {
            throw CronToolError.invalidCron(expression: request.expression, reason: "it never fires")
        }
        try await store.save(request.task)
        var lines = [
            String(localized: """
                Scheduled task \(request.task.id.uuidString) created. \(request.task.schedule.summary).
                """),
            String(localized: "Next run: \(CronToolFormatting.dateText(next))."),
            String(localized: "Runs only while the app is open.")
        ]
        if request.task.conversationID == nil {
            lines.append(String(localized: "The first run starts a new chat; later runs continue it."))
        }
        return ToolExecutionResult(text: lines.joined(separator: "\n"))
    }

    private func request(from arguments: String) throws -> (task: ScheduledTask, expression: String) {
        let data = Data(arguments.utf8)
        let decoded = try? JSONDecoder().decode(CronCreateArguments.self, from: data)
        let prompt = decoded?.prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !prompt.isEmpty else { throw CronToolError.emptyPrompt }
        guard prompt.count <= CronToolFormatting.maximumPromptLength else {
            throw CronToolError.promptTooLong(limit: CronToolFormatting.maximumPromptLength)
        }
        switch (decoded?.fireAt, decoded?.cron) {
        case (nil, nil): throw CronToolError.missingSchedule
        case (.some, .some): throw CronToolError.ambiguousSchedule
        default: break
        }
        let conversationID: UUID?
        if let value = decoded?.conversationID {
            guard let id = UUID(uuidString: value) else { throw CronToolError.invalidConversationID(value) }
            conversationID = id
        } else {
            conversationID = defaultConversationID
        }
        if let fireAt = decoded?.fireAt {
            guard let date = CronToolFormatting.fireDate(from: fireAt) else {
                throw CronToolError.invalidFireAt(fireAt)
            }
            return (ScheduledTask(prompt: prompt, conversationID: conversationID, schedule: .oneShot(fireAt: date)), "")
        }
        let expression = decoded?.cron?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        do {
            _ = try CronExpression(expression)
        } catch {
            throw CronToolError.invalidCron(expression: expression, reason: error.localizedDescription)
        }
        return (ScheduledTask(prompt: prompt, conversationID: conversationID, schedule: .cron(expression: expression)),
                expression)
    }
}

// MARK: - CronListTool

struct CronListTool: ChatToolProtocol {
    nonisolated static let name = "cron_list"

    private let store: ScheduledTaskStore
    private let now: @Sendable () -> Date

    init(store: ScheduledTaskStore = .shared, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: Self.name,
                description: "Lists scheduled tasks with their ID, schedule, next run, and prompt.",
                parameters: ToolParameters(type: "object", properties: [:], required: [])
            )
        )
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let tasks = try await store.tasks()
        guard !tasks.isEmpty else {
            return ToolExecutionResult(text: String(localized: "No scheduled tasks."))
        }
        let date = now()
        let listed = tasks.prefix(CronToolFormatting.maximumListedTasks)
        var lines = listed.map { task -> String in
            var line = "\(task.id.uuidString) | \(task.schedule.summary) | "
            if let next = task.nextRunDate(at: date) {
                line += String(localized: "next run \(CronToolFormatting.dateText(next))")
            } else {
                line += String(localized: "finished")
            }
            if let lastRunDate = task.lastRunDate, task.nextRunDate(at: date) != nil {
                line += String(localized: " | last run \(CronToolFormatting.dateText(lastRunDate))")
            }
            return line + " | " + CronToolFormatting.preview(task.prompt)
        }
        if tasks.count > listed.count {
            lines.append(String(localized: "And \(tasks.count - listed.count) more."))
        }
        return ToolExecutionResult(text: lines.joined(separator: "\n"))
    }
}

// MARK: - CronDeleteTool

struct CronDeleteTool: ChatToolProtocol {
    nonisolated static let name = "cron_delete"

    private let store: ScheduledTaskStore
    private let scheduler: any ScheduledTaskCancelling

    init(
        store: ScheduledTaskStore = .shared,
        scheduler: any ScheduledTaskCancelling = ScheduledTaskScheduler.shared
    ) {
        self.store = store
        self.scheduler = scheduler
    }

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: Self.name,
                description: "Deletes a scheduled task and cancels its run if one is in progress.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "task_id": ToolParameterProperty(
                            type: "string", description: "UUID from cron_list or cron_create."
                        )
                    ],
                    required: ["task_id"]
                )
            )
        )
    }

    func validateForAuthorization(arguments: String) throws {
        _ = try taskID(from: arguments)
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        let id = try taskID(from: arguments)
        guard try await store.delete(id: id) else {
            return ToolExecutionResult(text: String(localized: "No scheduled task with ID \(id.uuidString)."))
        }
        scheduler.cancelRun(taskID: id)
        return ToolExecutionResult(text: String(localized: "Scheduled task \(id.uuidString) deleted."))
    }

    private func taskID(from arguments: String) throws -> UUID {
        let decoded = try? JSONDecoder().decode(CronDeleteArguments.self, from: Data(arguments.utf8))
        guard let value = decoded?.taskID, let id = UUID(uuidString: value) else {
            let raw = decoded?.taskID ?? ""
            throw CronToolError.invalidTaskID(raw)
        }
        return id
    }
}

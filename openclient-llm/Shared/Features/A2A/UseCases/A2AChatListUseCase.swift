//
//  A2AChatListUseCase.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AContextChat

/// One locally grouped A2A chat: every task that shares a context.
nonisolated struct A2AContextChat: Equatable, Sendable {
    let contextID: String
    let tasks: [A2ATask]
    /// The latest of the tasks' order times. It is kept, because reading it out of the tasks
    /// parses the time of every message in them.
    let newestTimestamp: Date?

    /// The local title of the chat: the first user message when history kept it, otherwise the
    /// first artifact text the tasks hold. `tasks` is newest first, so both are read oldest first;
    /// reading them in list order named every chat after its latest message instead.
    var suggestedTitle: String {
        let oldestFirst = tasks.reversed()
        let firstUserText = oldestFirst
            .lazy
            .flatMap(\.history)
            .filter { $0.role == .user }
            .map(\.text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        if let firstUserText {
            return String(firstUserText.prefix(50))
        }
        let firstArtifactText = oldestFirst
            .lazy
            .flatMap(\.artifacts)
            .flatMap(\.parts)
            .compactMap(\.text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return firstArtifactText.map { String($0.prefix(50)) } ?? ""
    }
}

// MARK: - A2AChatListUseCase

nonisolated struct A2AChatListUseCase: Sendable {
    private let listTasks: @Sendable (A2ATaskQuery) async throws -> [A2ATask]

    init(repository: any A2ARepository) {
        self.listTasks = { query in
            try await repository.listTasks(query)
        }
    }

    func execute() async throws -> [A2AContextChat] {
        var query = A2ATaskQuery()
        query.includeArtifacts = false
        let tasks = try await listTasks(query)
        return await Self.groupConcurrently(tasks)
    }

    /// Groups the tasks off the caller's actor: an agent's whole history is read here, for the
    /// chat list and the reconcile, which both run on the main actor.
    @concurrent
    private static func groupConcurrently(_ tasks: [A2ATask]) async -> [A2AContextChat] {
        group(tasks)
    }

    static func group(_ newestFirstTasks: [A2ATask]) -> [A2AContextChat] {
        // Each task's time is read once, before the sort: reading it parses a time per message.
        let dated = newestFirstTasks.lazy
            .filter { !$0.contextID.isEmpty }
            .map { DatedTask(task: $0, date: orderTimestamp(for: $0)) }
        return Dictionary(grouping: dated, by: \.task.contextID)
            .map { contextID, tasks in
                A2AContextChat(
                    contextID: contextID,
                    tasks: tasks.sorted(by: taskOrder).map(\.task),
                    newestTimestamp: tasks.compactMap(\.date).max()
                )
            }
            .sorted(by: chatOrder)
    }

    static func orderTimestamp(for task: A2ATask) -> Date? {
        let historyTimestamps = task.history.compactMap { message -> Date? in
            guard case .string(let value)? = message.metadata["timestamp"] else { return nil }
            return A2ATimestamp.date(from: value)
        }
        return historyTimestamps.max() ?? task.status.timestamp
    }

    nonisolated private struct DatedTask {
        let task: A2ATask
        let date: Date?
    }

    private static func taskOrder(_ lhs: DatedTask, _ rhs: DatedTask) -> Bool {
        let left = lhs.date ?? .distantPast
        let right = rhs.date ?? .distantPast
        if left != right { return left > right }
        return lhs.task.id > rhs.task.id
    }

    private static func chatOrder(_ lhs: A2AContextChat, _ rhs: A2AContextChat) -> Bool {
        let left = lhs.newestTimestamp ?? .distantPast
        let right = rhs.newestTimestamp ?? .distantPast
        if left != right { return left > right }
        return lhs.contextID > rhs.contextID
    }
}

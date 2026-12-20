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

    var newestTimestamp: Date? {
        tasks.compactMap(A2AChatListUseCase.orderTimestamp(for:)).max()
    }

    /// The local title of the chat: the first user message when history kept it, otherwise the
    /// first artifact text the tasks hold.
    var suggestedTitle: String {
        let firstUserText = tasks
            .lazy
            .flatMap(\.history)
            .filter { $0.role == .user }
            .map(\.text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        if let firstUserText {
            return String(firstUserText.prefix(50))
        }
        let firstArtifactText = tasks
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
        return Self.group(tasks)
    }

    static func group(_ newestFirstTasks: [A2ATask]) -> [A2AContextChat] {
        let grouped = Dictionary(grouping: newestFirstTasks.filter { !$0.contextID.isEmpty }, by: \.contextID)
        return grouped.map { contextID, tasks in
            A2AContextChat(
                contextID: contextID,
                tasks: tasks.sorted(by: taskOrder)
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

    private static func taskOrder(_ lhs: A2ATask, _ rhs: A2ATask) -> Bool {
        let left = orderTimestamp(for: lhs) ?? .distantPast
        let right = orderTimestamp(for: rhs) ?? .distantPast
        if left != right { return left > right }
        return lhs.id > rhs.id
    }

    private static func chatOrder(_ lhs: A2AContextChat, _ rhs: A2AContextChat) -> Bool {
        let left = lhs.newestTimestamp ?? .distantPast
        let right = rhs.newestTimestamp ?? .distantPast
        if left != right { return left > right }
        return lhs.contextID > rhs.contextID
    }
}

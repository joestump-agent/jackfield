//
//  A2ATurnEngine+A2A.swift
//  openclient-llm
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2A transcript copy

extension A2ATurnEngine {
    /// After a first A2A turn ends without having named its context, read the task snapshot once
    /// so the chat learns the server-assigned context before writing the local conversation
    /// binding.
    func scheduleA2ATaskMirrorPersistence(taskID: String) {
        mirrorTask?.cancel()
        let a2aRepository = a2aRepository
        mirrorTask = Task { [weak self] in
            do {
                let task = try await a2aRepository.getTask(id: taskID, historyLength: nil)
                guard let self, !Task.isCancelled else { return }
                self.adoptServerContext(task.contextID, updatedAt: task.status.timestamp)
                self.settledTaskID = task.id.isEmpty ? taskID : task.id
                await self.persistMirror()
            } catch {
                await self?.persistMirror()
            }
        }
    }

    /// The context's transcript, read from its tasks with their artifacts.
    func loadA2ATranscript(contextID: String) async throws -> AgentTranscript {
        var query = A2ATaskQuery()
        query.contextID = contextID
        query.includeArtifacts = true
        return await Self.transcript(from: try await a2aRepository.listTasks(query))
    }

    /// Maps the tasks off the main actor: a long chat's tasks hold every message, tool result and
    /// surface it ever showed. The chat applies what comes back on its own actor.
    @concurrent
    nonisolated static func transcript(from tasks: [A2ATask]) async -> AgentTranscript {
        // The stored-transcript mapping is the richer rebuild: it keeps the agent's thinking,
        // its tool calls and their results, and its reply text apart, in the timeline order the
        // agent gave them, so a reopen writes the whole turn back into the local conversation.
        let entries = tasks
            .map { (task: $0, date: a2aOrderTimestamp($0) ?? .distantPast) }
            .sorted { $0.date < $1.date }
            .flatMap { KagentTurnEventMapper.entries(for: $0.task) }
        return AgentTranscript(
            entries: entries,
            lastActivityAt: tasks.compactMap { $0.status.timestamp }.max()
        )
    }

    nonisolated static func a2aOrderTimestamp(_ task: A2ATask) -> Date? {
        let historyDates = task.history.compactMap { a2aTimelinePosition(in: $0.metadata) }
        return historyDates.max() ?? task.status.timestamp
    }

    nonisolated private static func a2aTimelinePosition(in metadata: [String: A2AJSONValue]) -> Date? {
        guard case .string(let value)? = metadata["timestamp"] else { return nil }
        return A2ATimestamp.date(from: value)
    }
}

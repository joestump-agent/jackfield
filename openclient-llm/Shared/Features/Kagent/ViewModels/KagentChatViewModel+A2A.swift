//
//  KagentChatViewModel+A2A.swift
//  openclient-llm
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2A transcript copy

extension KagentChatViewModel {
    /// After a first A2A turn completes, read the task snapshot once so the chat learns the
    /// server-assigned context before writing the local conversation binding.
    func scheduleA2ATaskMirrorPersistence(taskID: String) {
        mirrorTask?.cancel()
        guard let a2aRepository else {
            scheduleMirrorPersistence()
            return
        }
        mirrorTask = Task { [weak self] in
            do {
                let task = try await a2aRepository.getTask(id: taskID, historyLength: nil)
                guard let self, !Task.isCancelled else { return }
                if !task.contextID.isEmpty {
                    self.agentContextID = task.contextID
                    if self.session == nil {
                        self.session = KagentSessionSummary(
                            id: task.contextID,
                            agentID: self.agent.id,
                            name: self.derivedMirrorTitle(),
                            state: .ready,
                            updatedAt: task.status.timestamp,
                            failureMessage: nil
                        )
                        self.onTargetChanged?()
                    }
                }
                self.settledTaskID = task.id.isEmpty ? taskID : task.id
                await self.persistMirror()
            } catch {
                await self?.persistMirror()
            }
        }
    }

    func loadA2ATranscript(contextID: String, repository: any A2ARepository) async throws -> KagentTranscript {
        var query = A2ATaskQuery()
        query.contextID = contextID
        query.includeArtifacts = true
        let tasks = try await repository.listTasks(query)
        // The stored-transcript mapping is the richer rebuild: it keeps the agent's thinking,
        // its tool calls and their results, and its reply text apart, in the timeline order the
        // agent gave them, so a reopen writes the whole turn back into the local conversation.
        let entries = tasks
            .sorted { lhs, rhs in
                (Self.a2aOrderTimestamp(lhs) ?? .distantPast) < (Self.a2aOrderTimestamp(rhs) ?? .distantPast)
            }
            .flatMap(KagentTurnEventMapper.entries(for:))
        return KagentTranscript(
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

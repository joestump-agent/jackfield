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
        let entries = tasks
            .sorted { lhs, rhs in
                (Self.a2aOrderTimestamp(lhs) ?? .distantPast) < (Self.a2aOrderTimestamp(rhs) ?? .distantPast)
            }
            .flatMap(Self.a2aEntries)
        return KagentTranscript(
            entries: entries,
            lastActivityAt: tasks.compactMap { $0.status.timestamp }.max()
        )
    }

    nonisolated static func a2aEntries(for task: A2ATask) -> [KagentTranscriptEntry] {
        var entries: [KagentTranscriptEntry] = []
        let userMessages = task.history.filter { $0.role == .user && !$0.text.isEmpty }
        for (index, message) in userMessages.enumerated() {
            let id = message.messageID.isEmpty ? "\(task.id)/history/\(index)" : message.messageID
            entries.append(.message(
                id: id,
                role: .user,
                text: message.text,
                sentAt: a2aTimelinePosition(in: message.metadata) ?? a2aOrderTimestamp(task)
            ))
        }
        if let message = task.status.message, message.role == .agent, !message.text.isEmpty {
            entries.append(.message(
                id: message.messageID.isEmpty ? "\(task.id)/status" : message.messageID,
                role: .agent,
                text: message.text,
                sentAt: a2aTimelinePosition(in: message.metadata) ?? task.status.timestamp
            ))
        }
        for artifact in task.artifacts where !artifact.artifactID.isEmpty {
            let text = artifact.parts.compactMap(\.text).joined()
            if !text.isEmpty {
                entries.append(.message(
                    id: artifact.artifactID,
                    role: .agent,
                    text: text,
                    sentAt: a2aTimelinePosition(in: artifact.metadata) ?? task.status.timestamp
                ))
            }
        }
        if task.status.state.isRunning {
            entries.append(.turnRunning(taskID: task.id))
        } else if task.status.state != .completed {
            entries.append(.turnEnded(id: "\(task.id)/end", state: kagentState(from: task.status.state)))
        }
        // The tokens the turn used ride the last text the agent wrote in it, as the stored
        // transcript path stamps them, timed by how long the task ran.
        let usage = KagentTurnEventMapper.timed(
            KagentTurnEventMapper.taskUsage(in: task.metadata)
                ?? KagentTurnEventMapper.latestArtifactUsage(in: task.artifacts),
            by: KagentTurnEventMapper.turnSeconds(
                from: KagentTurnEventMapper.date(task.metadata[KagentTurnEventMapper.taskCreatedAtKey]),
                to: task.status.timestamp
            )
        )
        if let usage {
            for index in entries.indices.reversed() {
                guard case .message(let id, .agent, let text, let sentAt, _) = entries[index] else { continue }
                entries[index] = .message(id: id, role: .agent, text: text, sentAt: sentAt, usage: usage)
                break
            }
        }
        return entries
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

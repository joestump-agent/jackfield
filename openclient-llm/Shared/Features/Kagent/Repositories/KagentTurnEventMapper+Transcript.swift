//
//  KagentTurnEventMapper+Transcript.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import SwiftProtobuf

/// A stored task read back as transcript entries: the same content a live turn's events bring,
/// without the stream.
nonisolated extension KagentTurnEventMapper {
    /// What one message or artifact of a task brought, with the place kagent gave it on the
    /// session's timeline.
    private struct Placed {
        let position: Date?
        var entries: [KagentTranscriptEntry]
    }

    /// The entries of one stored task, in the order the transcript shows them. kagent returns the
    /// user's messages and the agent's artifacts as two lists; a task that asked a question holds
    /// more than one user message, so the lists are put back in order by the timeline position
    /// kagent gave each item. A task without those positions reads as the user's messages, then
    /// the reply.
    static func entries(for task: Lf_A2a_V1_Task) -> [KagentTranscriptEntry] {
        let request = task.hasStatus ? questionRequest(in: task.status, taskID: task.id) : nil
        let placed = inTimelineOrder(userEntries(of: task) + replyEntries(of: task, asksQuestion: request != nil))
        // The turn took as long as its task did, when kagent said when it began and reached its state.
        var entries = withUsage(
            timed(
                taskUsage(in: task.metadata) ?? latestArtifactUsage(in: task.artifacts),
                by: turnSeconds(
                    from: date(task.metadata.fields[taskCreatedAtKey]),
                    to: task.hasStatus ? date(task.status.timestamp) : nil
                )
            ),
            on: placed.flatMap(\.entries)
        )
        if let request {
            entries.append(.questionAsked(request))
        } else if task.hasStatus {
            let state = state(task.status.state)
            if state.isTerminal, state != .completed {
                entries.append(.turnEnded(id: "\(task.id)/end", state: state))
            } else if state == .submitted || state == .working {
                entries.append(.turnRunning(taskID: task.id))
            }
        }
        return entries
    }

    private static func userEntries(of task: Lf_A2a_V1_Task) -> [Placed] {
        let createdAt = date(task.metadata.fields[taskCreatedAtKey])
        var placed: [Placed] = []
        for (index, message) in task.history.enumerated() where message.role == .user {
            let text = text(of: message.parts)
            guard !text.isEmpty else { continue }
            let id = message.messageID.isEmpty ? "\(task.id)/history/\(index)" : message.messageID
            let position = timelinePosition(in: message.metadata)
            placed.append(Placed(
                position: position,
                entries: [.message(id: id, role: .user, text: text, sentAt: position ?? createdAt)]
            ))
        }
        return placed
    }

    /// The agent's side of a stored task: its status text, then each artifact's thinking, text,
    /// and tools.
    /// - parameter asksQuestion: Whether the status is a question the chat can answer, whose
    ///   prose only repeats the questions.
    private static func replyEntries(of task: Lf_A2a_V1_Task, asksQuestion: Bool) -> [Placed] {
        // The status is stamped when the task reached its state, which is when the reply ended.
        let endedAt = task.hasStatus && task.status.hasTimestamp ? date(task.status.timestamp) : nil
        var placed: [Placed] = []
        let replyTexts = Set(task.artifacts.map { text(of: $0.parts) }.filter { !$0.isEmpty })
        if task.hasStatus, task.status.message.role == .agent, !asksQuestion {
            let text = text(of: task.status.message.parts)
            // A status message that repeats an artifact is the same reply arriving twice.
            if !text.isEmpty, !replyTexts.contains(text) {
                let position = timelinePosition(in: task.status.message.metadata)
                placed.append(Placed(position: position, entries: [
                    .message(id: "\(task.id)/status", role: .agent, text: text, sentAt: position ?? endedAt)
                ]))
            }
        }
        for artifact in task.artifacts where !artifact.artifactID.isEmpty {
            let position = timelinePosition(in: artifact.metadata)
            var entries: [KagentTranscriptEntry] = []
            let thought = thoughtText(of: artifact.parts)
            if !thought.isEmpty {
                entries.append(.thought(id: thoughtID(forArtifact: artifact.artifactID), text: thought))
            }
            let text = text(of: artifact.parts)
            if !text.isEmpty {
                entries.append(
                    .message(id: artifact.artifactID, role: .agent, text: text, sentAt: position ?? endedAt)
                )
            }
            entries += toolActivities(in: artifact).map { .tool($0) }
            entries += a2uiBatches(in: artifact).map { .a2ui($0) }
            if !entries.isEmpty {
                placed.append(Placed(position: position, entries: entries))
            }
        }
        return placed
    }

    /// Sorts by kagent's timeline when it placed every item; items it placed at the same time
    /// keep the order they were read in. One item without a place leaves the order alone.
    private static func inTimelineOrder(_ placed: [Placed]) -> [Placed] {
        let positions = placed.compactMap(\.position)
        guard positions.count == placed.count else { return placed }
        return zip(positions, placed).enumerated()
            .sorted { left, right in
                left.element.0 == right.element.0 ? left.offset < right.offset : left.element.0 < right.element.0
            }
            .map(\.element.1)
    }

    /// Puts a turn's usage on the last text of its reply, where the chat shows it.
    private static func withUsage(
        _ usage: TokenUsage?, on entries: [KagentTranscriptEntry]
    ) -> [KagentTranscriptEntry] {
        guard let usage else { return entries }
        var entries = entries
        for index in entries.indices.reversed() {
            guard case .message(let id, .agent, let text, let sentAt, _) = entries[index] else { continue }
            entries[index] = .message(id: id, role: .agent, text: text, sentAt: sentAt, usage: usage)
            break
        }
        return entries
    }
}

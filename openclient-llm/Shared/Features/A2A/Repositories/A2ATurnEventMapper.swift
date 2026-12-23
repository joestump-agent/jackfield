//
//  A2ATurnEventMapper.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2ATurnEventMapper

/// Turns a task's snapshots and updates into feature events, in arrival order. Every string an
/// agent wrote is carried as data: nothing here reads text, a file name, or a URL as an
/// instruction.
nonisolated enum A2ATurnEventMapper {
    /// One turn's worth of mapping state. A value is used for exactly one stream, in order.
    struct Turn {
        private(set) var taskID: String?
        private(set) var isFinished = false
        private var state: A2ATaskState?
        private var statusTimestamp: Date?
        /// Whether any frame arrived at all, which tells a stream that closed before its first
        /// frame from one that carried content but never named a task.
        private var receivedAnyFrame = false
        /// Artifact id to the content already told of.
        private var artifactParts: [String: [A2APart]] = [:]
        private var deliveredMessages: Set<String> = []

        // MARK: Snapshots

        /// The events of a task as it stands: the first frame of a stream, or one answer of a
        /// turn that is polled. Content already told of is not repeated.
        mutating func events(for task: A2ATask) -> [A2ATurnEvent] {
            receivedAnyFrame = true
            var events = started(task.id, contextID: task.contextID)
            events += historyEvents(task.history)
            if let message = task.status.message {
                events += historyEvents([message])
            }
            events += stateEvents(task.status)
            for artifact in task.artifacts {
                events += artifactEvents(artifact, appends: false)
            }
            events += finishEvent(for: task.status)
            return events
        }

        // MARK: Updates

        mutating func events(for update: A2AArtifactUpdate) -> [A2ATurnEvent] {
            receivedAnyFrame = true
            var events = started(update.taskID, contextID: update.contextID)
            events += artifactEvents(update.artifact, appends: update.appends)
            return events
        }

        /// A message outside a task: a direct reply, which is whole when its stream ends.
        mutating func events(forMessage message: A2AMessage) -> [A2ATurnEvent] {
            receivedAnyFrame = true
            var events: [A2ATurnEvent] = []
            // A direct reply names the context it answered in. A new chat has no context until
            // one does, so the message is what its chat is keyed by.
            events += started(
                message.taskID.isEmpty ? message.messageID : message.taskID, contextID: message.contextID
            )
            events += historyEvents([message])
            return events
        }

        /// The events of a status update: the message it carries, the state and time it names,
        /// and the end of the turn when the state settles it.
        mutating func statusEvents(_ status: A2ATaskStatus) -> [A2ATurnEvent] {
            receivedAnyFrame = true
            var events = historyEvents([status.message].compactMap { $0 })
            events += stateEvents(status)
            events += finishEvent(for: status)
            return events
        }

        private mutating func stateEvents(_ status: A2ATaskStatus) -> [A2ATurnEvent] {
            var events: [A2ATurnEvent] = []
            if state != status.state {
                state = status.state
                events.append(.stateChanged(status.state))
            }
            if let timestamp = status.timestamp, timestamp != statusTimestamp {
                statusTimestamp = timestamp
                events.append(.statusTimestamp(timestamp))
            }
            return events
        }

        /// The end of the turn, once the state settles it. The specification's streams end on a
        /// terminal state; a turn in Jackfield ends on a waiting one too, because nothing more
        /// arrives until the user answers.
        private mutating func finishEvent(for status: A2ATaskStatus) -> [A2ATurnEvent] {
            guard status.state.isSettled, !isFinished else { return [] }
            isFinished = true
            return [.finished(status.state)]
        }

        /// The events for a stream that ended cleanly. A stream that closed before its first
        /// frame is a failed one: the server said nothing at all. A task that did not settle was
        /// cut off, and is reported in the state it was last seen in.
        func streamEnded() -> [A2ATurnEvent] {
            guard !isFinished else { return [] }
            guard receivedAnyFrame else { return [.failed(.transportFailure)] }
            guard let taskID, !taskID.isEmpty else { return [.finished(.completed)] }
            return [.finished(state ?? .completed)]
        }

        // MARK: Private

        private mutating func started(_ id: String, contextID: String) -> [A2ATurnEvent] {
            // A turn runs as one task; frames after the first only name it again.
            guard !id.isEmpty, taskID == nil else { return [] }
            taskID = id
            return [.taskStarted(id: id, contextID: contextID)]
        }

        private mutating func historyEvents(_ messages: [A2AMessage]) -> [A2ATurnEvent] {
            var events: [A2ATurnEvent] = []
            for message in messages where !deliveredMessages.contains(message.messageID) {
                // A message without an id cannot be told from the next one, so it is not held back.
                if !message.messageID.isEmpty { deliveredMessages.insert(message.messageID) }
                events.append(.message(message))
            }
            return events
        }

        /// The events of an artifact's content. An update that appends adds to what was told; one
        /// that does not, and a snapshot, state the whole of it, and say nothing when that is
        /// what was already told. Text goes by its artifact's id, as the chat's blocks do.
        private mutating func artifactEvents(_ artifact: A2AArtifact, appends: Bool) -> [A2ATurnEvent] {
            let known = artifactParts[artifact.artifactID] ?? []
            if appends {
                artifactParts[artifact.artifactID] = known + artifact.parts
            } else {
                guard known != artifact.parts else { return [] }
                artifactParts[artifact.artifactID] = artifact.parts
            }
            let text = artifact.parts.compactMap(\.text).joined()
            var events: [A2ATurnEvent] = []
            if !text.isEmpty {
                events.append(
                    appends
                        ? .textAppended(id: artifact.artifactID, text: text)
                        : .textReplaced(id: artifact.artifactID, text: text)
                )
            }
            for (index, part) in artifact.parts.enumerated() where part.text == nil {
                // A part carries no id of its own; its place in the artifact is what names it.
                let id = artifact.parts.count == 1 ? artifact.artifactID : "\(artifact.artifactID)#\(index)"
                events.append(.part(id: id, part: part))
            }
            return events
        }
    }
}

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
        /// The usage the turn last reported, so the same count is not told twice.
        private var reportedUsage: TokenUsage?
        /// Whether a task's total has been reported: an artifact's count stands in for it only
        /// until the total arrives, then never replaces it.
        private var hasTaskUsage = false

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
            events += usageEvents(
                task: A2ATurnEventMapper.taskUsage(in: task.metadata),
                latestCall: A2ATurnEventMapper.latestArtifactUsage(in: task.artifacts)
            )
            if task.status.state == .inputRequired, !isFinished,
               let request = A2ATurnEventMapper.questionRequest(in: task.status, taskID: task.id) {
                events.append(.questionAsked(request))
            }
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
            events += usageEvents(
                task: nil,
                latestCall: A2ATurnEventMapper.artifactUsage(in: update.artifact.metadata)
                    ?? A2ATurnEventMapper.artifactUsage(in: update.metadata)
            )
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

        /// The events of a status update: the message it carries, the state and time it names, the
        /// questions a waiting status parks on, and the end of the turn when the state settles it.
        /// A turn may be made of status updates alone, so the first one names the task too.
        mutating func statusEvents(
            _ status: A2ATaskStatus, taskID: String = "", contextID: String = ""
        ) -> [A2ATurnEvent] {
            receivedAnyFrame = true
            var events = started(taskID, contextID: contextID)
            events += historyEvents([status.message].compactMap { $0 })
            events += stateEvents(status)
            if status.state == .inputRequired, !isFinished,
               let request = A2ATurnEventMapper.questionRequest(in: status, taskID: taskID) {
                events.append(.questionAsked(request))
            }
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

        /// The tokens a whole task used are the turn's total; one of its artifacts' is a single
        /// model call, which stands in for the total only until the total arrives. Either way the
        /// count is told once, and the latest one wins.
        private mutating func usageEvents(task: TokenUsage?, latestCall: TokenUsage?) -> [A2ATurnEvent] {
            if task != nil { hasTaskUsage = true }
            guard let usage = task ?? (hasTaskUsage ? nil : latestCall), usage != reportedUsage else { return [] }
            reportedUsage = usage
            return [.usageReported(usage)]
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
        /// what was already told. The agent's thinking goes by an id of its own, beside the reply.
        /// A data part is named by its place in the whole artifact, as a reloaded task names it, so
        /// a snapshot lands on the rows the stream already made; the bridge scopes it to the task.
        private mutating func artifactEvents(_ artifact: A2AArtifact, appends: Bool) -> [A2ATurnEvent] {
            let known = artifactParts[artifact.artifactID] ?? []
            let firstIndex = appends ? known.count : 0
            if appends {
                artifactParts[artifact.artifactID] = known + artifact.parts
            } else {
                guard known != artifact.parts else { return [] }
                artifactParts[artifact.artifactID] = artifact.parts
            }
            let thought = artifact.parts.filter { A2ATurnEventMapper.isThoughtPart($0) }.compactMap(\.text).joined()
            let text = artifact.parts
                .filter { $0.text != nil && !A2ATurnEventMapper.isThoughtPart($0) }
                .compactMap(\.text).joined()
            var events: [A2ATurnEvent] = []
            if !thought.isEmpty {
                events.append(
                    appends
                        ? .textAppended(id: "\(artifact.artifactID)/thought", text: thought)
                        : .textReplaced(id: "\(artifact.artifactID)/thought", text: thought)
                )
            }
            if !text.isEmpty {
                events.append(
                    appends
                        ? .textAppended(id: artifact.artifactID, text: text)
                        : .textReplaced(id: artifact.artifactID, text: text)
                )
            }
            for (index, part) in artifact.parts.enumerated() where part.text == nil {
                // A part carries no id of its own; its place in the artifact is what names it.
                let id = AgentTranscriptID.tool(
                    taskID: nil, artifactID: artifact.artifactID, index: firstIndex + index
                )
                if KagentTurnEventMapper.isA2UI(part) {
                    let batch = a2uiBatch(in: part, artifactID: artifact.artifactID, index: firstIndex + index)
                    if let batch {
                        events.append(.a2ui(batch))
                        continue
                    }
                }
                events.append(.part(id: id, part: part))
            }
            return events
        }
    }

    // MARK: - Readers

    /// The A2UI batch a part holds, named by the artifact and its place in it, or `nil` when the
    /// part holds no messages.
    private static func a2uiBatch(in part: A2APart, artifactID: String, index: Int) -> A2UIBatch? {
        let messages = KagentTurnEventMapper.a2uiMessages(in: part)
        guard !messages.isEmpty else { return nil }
        return A2UIBatch(
            id: AgentTranscriptID.a2ui(taskID: nil, artifactID: artifactID, index: index),
            messages: messages,
            surfaceIDs: messages.compactMap {
                KagentTurnEventMapper.surfaceID(in: $0, named: KagentTurnEventMapper.createSurfaceKey)
            },
            deletedSurfaceIDs: messages.compactMap {
                KagentTurnEventMapper.surfaceID(in: $0, named: KagentTurnEventMapper.deleteSurfaceKey)
            }
        )
    }

    /// A text part that is the model's reasoning rather than its answer, as kagent marks it.
    static func isThoughtPart(_ part: A2APart) -> Bool {
        if case .bool(true)? = part.metadata[KagentTurnEventMapper.thoughtKey] { return true }
        return false
    }

    /// The tokens a whole task used, on the task's metadata.
    static func taskUsage(in metadata: [String: A2AJSONValue]) -> TokenUsage? {
        usage(
            metadata[KagentTurnEventMapper.taskUsageKey],
            input: "inputTokens", output: "outputTokens", total: "totalTokens"
        )
    }

    /// The tokens of the model call that produced an artifact, on its metadata.
    static func artifactUsage(in metadata: [String: A2AJSONValue]) -> TokenUsage? {
        usage(
            metadata[KagentTurnEventMapper.artifactUsageKey],
            input: "promptTokenCount", output: "candidatesTokenCount", total: "totalTokenCount"
        )
    }

    /// The usage of the last artifact that carries one.
    static func latestArtifactUsage(in artifacts: [A2AArtifact]) -> TokenUsage? {
        artifacts.reversed().lazy.compactMap { artifactUsage(in: $0.metadata) }.first
    }

    private static func usage(
        _ value: A2AJSONValue?, input: String, output: String, total: String
    ) -> TokenUsage? {
        guard case .object(let object)? = value else { return nil }
        let promptTokens = count(object[input]) ?? 0
        let completionTokens = count(object[output]) ?? 0
        let totalTokens = count(object[total]) ?? promptTokens + completionTokens
        // A count of nothing is a turn that has not run yet, not a usage to show.
        guard totalTokens > 0 else { return nil }
        return TokenUsage(promptTokens: promptTokens, completionTokens: completionTokens, totalTokens: totalTokens)
    }

    private static func count(_ value: A2AJSONValue?) -> Int? {
        guard case .number(let number)? = value, number >= 0, number <= 1_000_000_000_000 else { return nil }
        return Int(number)
    }

    /// The questions an `input-required` status parks on, read from the message that carries the
    /// `ask_user_request` under the human-in-the-loop extension. A pause without a whole request
    /// is no request.
    static func questionRequest(in status: A2ATaskStatus, taskID: String) -> KagentQuestionRequest? {
        guard status.state == .inputRequired, let message = status.message, !taskID.isEmpty,
              message.extensions.contains(KagentTurnEventMapper.humanInputExtensionURI),
              case .object(let payload)? = message.metadata[KagentTurnEventMapper.humanInputExtensionURI],
              case .string(let type)? = payload["type"], type == KagentTurnEventMapper.askUserRequestType,
              case .string(let id)? = payload["id"], !id.isEmpty, id.utf8.count <= 256,
              case .array(let questions)? = payload["questions"],
              !questions.isEmpty, questions.count <= KagentQuestionRequest.maximumQuestions else { return nil }
        var parsed: [KagentQuestion] = []
        for question in questions {
            guard case .object(let fields) = question,
                  case .string(let prompt)? = fields["question"],
                  !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var choices: [String] = []
            if case .array(let choiceValues)? = fields["choices"] {
                choices = choiceValues.prefix(KagentQuestion.maximumChoices).compactMap { value in
                    guard case .string(let text) = value, !text.isEmpty else { return nil }
                    return String(text.prefix(KagentQuestion.maximumChoiceLength))
                }
            }
            var allowsMultiple = false
            if case .bool(let flag)? = fields["multiple"] { allowsMultiple = flag }
            parsed.append(KagentQuestion(
                prompt: String(prompt.prefix(KagentQuestion.maximumPromptLength)),
                choices: choices,
                allowsMultiple: allowsMultiple
            ))
        }
        return KagentQuestionRequest(id: id, taskID: taskID, questions: parsed)
    }
}

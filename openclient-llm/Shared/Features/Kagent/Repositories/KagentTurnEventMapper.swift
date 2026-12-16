//
//  KagentTurnEventMapper.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf

/// Turns A2A messages into feature events. Every agent-authored string is carried as data:
/// nothing here reads a tool name, argument, or text as an instruction.
nonisolated enum KagentTurnEventMapper {
    /// The metadata key kagent marks a tool call or its result with.
    nonisolated static let partTypeKey = "kagent.dev/a2a/part-type"

    /// The longest tool argument or response shown, in bytes of JSON text.
    nonisolated static let maximumToolPayloadBytes = 32_768

    // MARK: - Stream frames

    /// One turn's worth of mapping state. A value is used for exactly one stream, in order.
    struct Turn {
        private(set) var taskID: String?
        private var isFinished = false
        /// Artifact id to the block id its text is shown under.
        private var textBlockIDs: [String: String] = [:]
        private var textOnlyBlocks: Set<String> = []
        /// Agent status messages not yet matched by an artifact: message id to text.
        private var unmatchedStatusTexts: [String: String] = [:]
        private var deliveredToolIDs: Set<String> = []
        private var hasTask = false
        private var hasTaskUsage = false
        private var reportedUsage: TokenUsage?
        private var messageCount = 0
        private var isStreamEnded = false

        mutating func events(for result: StreamResult<Lf_A2a_V1_StreamResponse>) -> [KagentTurnEvent] {
            if let response = result.messageValue {
                return events(for: response)
            }
            guard case .complete(let code, let error, _) = result else { return [] }
            isStreamEnded = true
            if let failure = KagentError(streamCode: code, error: error) { return [.failed(failure)] }
            guard !isFinished else { return [] }
            // A reply that never named a task is whole when its stream ends cleanly.
            return [.finished(hasTask ? .interrupted : .completed)]
        }

        /// The events for a response stream that closed without a completion result. Connect
        /// reports the end as that result and then closes the stream, so this is asked twice.
        func streamEnded() -> [KagentTurnEvent] {
            guard !isStreamEnded, !isFinished else { return [] }
            // A reply that never named a task is whole when its stream ends cleanly.
            return [.finished(hasTask ? .interrupted : .completed)]
        }

        private mutating func events(for response: Lf_A2a_V1_StreamResponse) -> [KagentTurnEvent] {
            var events: [KagentTurnEvent] = []
            switch response.payload {
            case .task(let task):
                events += started(task.id)
                events += usageEvents(
                    task: KagentTurnEventMapper.taskUsage(in: task.metadata),
                    latestCall: KagentTurnEventMapper.latestArtifactUsage(in: task.artifacts)
                )
                if task.hasStatus {
                    events += statusEvents(task.status, taskID: task.id)
                }
                events += artifactEvents(task.artifacts, isSnapshot: true)
            case .statusUpdate(let update):
                events += started(update.taskID)
                // The update that ends an execution carries the task's total.
                events += usageEvents(
                    task: KagentTurnEventMapper.taskUsage(in: update.metadata),
                    latestCall: KagentTurnEventMapper.artifactUsage(in: update.metadata)
                )
                if update.hasStatus {
                    events += statusEvents(update.status, taskID: update.taskID)
                }
            case .artifactUpdate(let update):
                events += started(update.taskID)
                if update.hasArtifact {
                    events += artifactEvents([update.artifact], isSnapshot: false, appends: update.append)
                }
                events += usageEvents(
                    task: nil,
                    latestCall: KagentTurnEventMapper.artifactUsage(in: update.artifact.metadata)
                        ?? KagentTurnEventMapper.artifactUsage(in: update.metadata)
                )
            case .message(let message):
                events += messageEvents(message)
            case .none:
                break
            }
            return events
        }

        private mutating func started(_ id: String) -> [KagentTurnEvent] {
            // A turn runs as one task; frames after the first only name it again.
            guard !id.isEmpty, taskID == nil else { return [] }
            taskID = id
            hasTask = true
            return [.taskStarted(id: id)]
        }

        /// The task's own count is the turn's total. An artifact's count is one model call: it is
        /// what the turn used until the total arrives, and never replaces it.
        private mutating func usageEvents(task: TokenUsage?, latestCall: TokenUsage?) -> [KagentTurnEvent] {
            if task != nil { hasTaskUsage = true }
            guard let usage = task ?? (hasTaskUsage ? nil : latestCall), usage != reportedUsage else { return [] }
            reportedUsage = usage
            return [.usageReported(usage)]
        }

        /// A reply the server sends as a message rather than as task events.
        private mutating func messageEvents(_ message: Lf_A2a_V1_Message) -> [KagentTurnEvent] {
            guard message.role == .agent else { return [] }
            let text = KagentTurnEventMapper.text(of: message.parts)
            guard !text.isEmpty else { return [] }
            messageCount += 1
            let id = message.messageID.isEmpty ? "message/\(messageCount)" : message.messageID
            guard textBlockIDs[id] == nil else { return [] }
            textBlockIDs[id] = id
            textOnlyBlocks.insert(id)
            return [.textReplaced(id: id, text: text)]
        }

        private mutating func statusEvents(
            _ status: Lf_A2a_V1_TaskStatus, taskID: String
        ) -> [KagentTurnEvent] {
            var events: [KagentTurnEvent] = []
            let state = KagentTurnEventMapper.state(status.state)
            if state.isTerminal, !isFinished {
                isFinished = true
                events.append(.finished(state))
            } else if !isFinished {
                events.append(.stateChanged(state))
            }
            if status.hasMessage, status.message.role == .agent {
                let text = KagentTurnEventMapper.text(of: status.message.parts)
                let messageID = status.message.messageID.isEmpty ? "\(taskID)/status" : status.message.messageID
                if !text.isEmpty, textBlockIDs[messageID] == nil {
                    textBlockIDs[messageID] = messageID
                    textOnlyBlocks.insert(messageID)
                    unmatchedStatusTexts[messageID] = text
                    events.append(.textReplaced(id: messageID, text: text))
                }
            }
            return events
        }

        // MARK: Artifacts

        private mutating func artifactEvents(
            _ artifacts: [Lf_A2a_V1_Artifact], isSnapshot: Bool, appends: Bool = false
        ) -> [KagentTurnEvent] {
            var events: [KagentTurnEvent] = []
            for artifact in artifacts where !artifact.artifactID.isEmpty {
                let activities = toolActivities(in: artifact)
                let text = KagentTurnEventMapper.text(of: artifact.parts)
                if !text.isEmpty {
                    events += textEvents(
                        artifactID: artifact.artifactID, text: text,
                        appends: appends && !isSnapshot && activities.isEmpty,
                        isTextOnly: activities.isEmpty
                    )
                }
                for activity in activities {
                    // A snapshot repeats what the stream already delivered under the same ids.
                    guard !deliveredToolIDs.contains(activity.id) else { continue }
                    deliveredToolIDs.insert(activity.id)
                    events.append(activity.response == nil ? .toolCall(activity) : .toolResult(activity))
                }
            }
            return events
        }

        private mutating func textEvents(
            artifactID: String, text: String, appends: Bool, isTextOnly: Bool
        ) -> [KagentTurnEvent] {
            var id = textBlockIDs[artifactID]
            if id == nil, let matched = unmatchedStatusTexts.first(where: { $0.value == text })?.key {
                // The reply arrived as status text and again as its artifact: one block, already shown.
                unmatchedStatusTexts.removeValue(forKey: matched)
                textBlockIDs[artifactID] = matched
                return []
            }
            let blockID = id ?? artifactID
            let appendsText = appends && textOnlyBlocks.contains(blockID)
            textBlockIDs[artifactID] = blockID
            if isTextOnly { textOnlyBlocks.insert(blockID) }
            guard appendsText, !text.isEmpty else {
                return [.textReplaced(id: blockID, text: text)]
            }
            return [.textAppended(id: blockID, text: text)]
        }

    }

    /// The tool calls and results among an artifact's parts.
    static func toolActivities(in artifact: Lf_A2a_V1_Artifact) -> [KagentToolActivity] {
        artifact.parts.enumerated().compactMap { index, part in
            KagentTurnEventMapper.toolActivity(part, artifactID: artifact.artifactID, index: index)
        }
    }

    private static func toolActivity(
        _ part: Lf_A2a_V1_Part, artifactID: String, index: Int
    ) -> KagentToolActivity? {
        guard case .data(let value)? = part.content, case .structValue(let object)? = value.kind else { return nil }
        let fields = object.fields
        let isResult: Bool
        switch string(part.metadata.fields[partTypeKey]) {
        case "function_call": isResult = false
        case "function_response": isResult = true
        default: return nil
        }
        guard let name = string(fields["name"]) else { return nil }
        return KagentToolActivity(
            id: "\(artifactID)/\(index)",
            callID: string(fields["id"]) ?? "",
            name: name,
            arguments: boundedJSON(fields[isResult ? "response" : "args"]),
            response: isResult ? boundedJSON(fields["response"]) : nil
        )
    }

    // MARK: - Transcript

        /// The entries of one stored task, in the order the transcript shows them: the user's
        /// messages, then the artifacts of the agent's reply, then how the turn ended, or that it
        /// has not ended yet.
        static func entries(for task: Lf_A2a_V1_Task) -> [KagentTranscriptEntry] {
            var entries = userEntries(of: task)
            entries += withUsage(
                taskUsage(in: task.metadata) ?? latestArtifactUsage(in: task.artifacts), on: replyEntries(of: task)
            )
            if task.hasStatus {
                let state = state(task.status.state)
                if state.isTerminal, state != .completed {
                    entries.append(.turnEnded(id: "\(task.id)/end", state: state))
                } else if state == .submitted || state == .working {
                    entries.append(.turnRunning(taskID: task.id))
                }
            }
            return entries
        }

        private static func userEntries(of task: Lf_A2a_V1_Task) -> [KagentTranscriptEntry] {
            let createdAt = date(task.metadata.fields[taskCreatedAtKey])
            var entries: [KagentTranscriptEntry] = []
            for (index, message) in task.history.enumerated() where message.role == .user {
                let text = text(of: message.parts)
                guard !text.isEmpty else { continue }
                let id = message.messageID.isEmpty ? "\(task.id)/history/\(index)" : message.messageID
                let sentAt = timelinePosition(in: message.metadata) ?? createdAt
                entries.append(.message(id: id, role: .user, text: text, sentAt: sentAt))
            }
            return entries
        }

        /// The agent's side of a stored task: its status text, then each artifact's text and tools.
        private static func replyEntries(of task: Lf_A2a_V1_Task) -> [KagentTranscriptEntry] {
            // The status is stamped when the task reached its state, which is when the reply ended.
            let endedAt = task.hasStatus && task.status.hasTimestamp ? date(task.status.timestamp) : nil
            var entries: [KagentTranscriptEntry] = []
            let replyTexts = Set(task.artifacts.map { text(of: $0.parts) }.filter { !$0.isEmpty })
            if task.hasStatus, task.status.message.role == .agent {
                let text = text(of: task.status.message.parts)
                // A status message that repeats an artifact is the same reply arriving twice.
                if !text.isEmpty, !replyTexts.contains(text) {
                    let sentAt = timelinePosition(in: task.status.message.metadata) ?? endedAt
                    entries.append(.message(id: "\(task.id)/status", role: .agent, text: text, sentAt: sentAt))
                }
            }
            for artifact in task.artifacts where !artifact.artifactID.isEmpty {
                let text = text(of: artifact.parts)
                if !text.isEmpty {
                    let sentAt = timelinePosition(in: artifact.metadata) ?? endedAt
                    entries.append(.message(id: artifact.artifactID, role: .agent, text: text, sentAt: sentAt))
                }
                for activity in toolActivities(in: artifact) {
                    entries.append(.tool(activity))
                }
            }
            return entries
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

        // MARK: - Readers

        static func state(_ state: Lf_A2a_V1_TaskState) -> KagentTurnState {
            switch state {
            case .submitted: .submitted
            case .working: .working
            case .completed: .completed
            case .failed: .failed
            case .canceled: .cancelled
            case .rejected: .rejected
            case .inputRequired: .inputRequired
            case .authRequired: .authRequired
            case .unspecified, .UNRECOGNIZED: .unknown
            }
        }

        /// The text parts of a message joined, with adjacent parts concatenated.
        static func text(of parts: [Lf_A2a_V1_Part]) -> String {
            parts.reduce(into: "") { text, part in
                if case .text(let value)? = part.content { text += value }
            }
        }

        private static func string(_ value: Google_Protobuf_Value?) -> String? {
            guard case .stringValue(let text)? = value?.kind, !text.isEmpty else { return nil }
            return text
        }

        /// A JSON value as compact text, cut when it is too large to show.
        private static func boundedJSON(_ value: Google_Protobuf_Value?) -> String {
            guard let value, let data = try? value.jsonUTF8Data(), let text = String(data: data, encoding: .utf8) else {
                return ""
            }
            guard text.utf8.count > maximumToolPayloadBytes else { return text }
            let cut = text.prefix(maximumToolPayloadBytes / 2)
            return cut + "…"
        }
}

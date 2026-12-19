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
        /// Batch id to the messages already delivered under it.
        private var deliveredA2UIBatches: [String: [Data]] = [:]
        private var thoughtBlockIDs: Set<String> = []
        private var hasTask = false
        private var hasTaskUsage = false
        /// When kagent created the turn's task, from the first frame that said.
        private var createdAt: Date?
        private var reportedUsage: TokenUsage?
        /// The newest status timestamp a frame of this stream has carried, so that the same one
        /// is not said twice.
        private var reportedStatusDate: Date?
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
                noteCreatedAt(in: task.metadata)
                events += usageEvents(
                    task: KagentTurnEventMapper.timed(
                        KagentTurnEventMapper.taskUsage(in: task.metadata),
                        by: KagentTurnEventMapper.turnSeconds(
                            from: createdAt, to: KagentTurnEventMapper.date(task.status.timestamp)
                        )
                    ),
                    latestCall: KagentTurnEventMapper.latestArtifactUsage(in: task.artifacts)
                )
                if task.hasStatus {
                    events += statusEvents(task.status, taskID: task.id)
                }
                events += artifactEvents(task.artifacts, isSnapshot: true)
            case .statusUpdate(let update):
                events += started(update.taskID)
                // The update that ends an execution carries the task's total.
                noteCreatedAt(in: update.metadata)
                events += usageEvents(
                    task: KagentTurnEventMapper.timed(
                        KagentTurnEventMapper.taskUsage(in: update.metadata),
                        by: KagentTurnEventMapper.turnSeconds(
                            from: createdAt, to: KagentTurnEventMapper.date(update.status.timestamp)
                        )
                    ),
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

        /// When kagent created the task, from the first frame that carries it.
        private mutating func noteCreatedAt(in metadata: Google_Protobuf_Struct) {
            createdAt = createdAt ?? KagentTurnEventMapper.date(metadata.fields[KagentTurnEventMapper.taskCreatedAtKey])
        }

        private mutating func started(_ id: String) -> [KagentTurnEvent] {
            // A turn runs as one task; frames after the first only name it again.
            guard !id.isEmpty, taskID == nil else { return [] }
            taskID = id
            hasTask = true
            return [.taskStarted(id: id)]
        }

        /// The task's own count is the turn's total, with the time the turn took when kagent said.
        /// An artifact's count is one model call: it is what the turn used until the total arrives,
        /// never replaces it, and states no time.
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
            // The status' time is what a later check of the session compares it against.
            if let stamped = KagentTurnEventMapper.date(status.timestamp), stamped != reportedStatusDate {
                reportedStatusDate = stamped
                events.append(.statusTimestamp(stamped))
            }
            let state = KagentTurnEventMapper.state(status.state)
            let request = KagentTurnEventMapper.questionRequest(in: status, taskID: taskID)
            if state.isTerminal, !isFinished {
                isFinished = true
                if let request { events.append(.questionAsked(request)) }
                events.append(.finished(state))
            } else if !isFinished {
                events.append(.stateChanged(state))
            }
            // A status that asks carries its questions as prose too, which the request replaces.
            if request == nil, status.hasMessage, status.message.role == .agent {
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
                let thought = KagentTurnEventMapper.thoughtText(of: artifact.parts)
                if !thought.isEmpty {
                    events.append(
                        thoughtEvent(artifactID: artifact.artifactID, text: thought, appends: appends && !isSnapshot)
                    )
                }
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
                for batch in KagentTurnEventMapper.a2uiBatches(in: artifact) {
                    // A snapshot repeats what the stream already delivered; a part rewritten
                    // under the same index is new messages.
                    guard deliveredA2UIBatches[batch.id] != batch.messages else { continue }
                    deliveredA2UIBatches[batch.id] = batch.messages
                    events.append(.a2ui(batch))
                }
            }
            return events
        }

        /// A chunk continues the thought already shown; anything else is the whole of it.
        private mutating func thoughtEvent(artifactID: String, text: String, appends: Bool) -> KagentTurnEvent {
            let id = KagentTurnEventMapper.thoughtID(forArtifact: artifactID)
            let isKnown = !thoughtBlockIDs.insert(id).inserted
            return appends && isKnown ? .thoughtAppended(id: id, text: text) : .thoughtReplaced(id: id, text: text)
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
        // An artifact is one model response: its usage is that of the calls it made.
        let usage = artifactUsage(in: artifact.metadata)
        return artifact.parts.enumerated().compactMap { index, part in
            var activity = KagentTurnEventMapper.toolActivity(part, artifactID: artifact.artifactID, index: index)
            if activity?.response == nil { activity?.usage = usage }
            return activity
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
        // `ask_user` answers its call at once to say that it waits: the call has no result yet.
        if isResult, isWaitingForAnswer(name: name, response: fields["response"]) { return nil }
        return KagentToolActivity(
            id: "\(artifactID)/\(index)",
            callID: string(fields["id"]) ?? "",
            name: name,
            arguments: boundedJSON(fields[isResult ? "response" : "args"]),
            response: isResult ? boundedJSON(fields["response"]) : nil
        )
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

    /// The text parts of a message joined, with adjacent parts concatenated. What the agent
    /// thought is not part of what it said.
    static func text(of parts: [Lf_A2a_V1_Part]) -> String {
        parts.reduce(into: "") { text, part in
            if case .text(let value)? = part.content, !isThought(part) { text += value }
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

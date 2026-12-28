//
//  KagentTurnEventMapper.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Turns an agent's A2A content into the feature events and transcript entries the agent chat
/// shows. This is the plugin-shaped seam the kagent extensions plug into: human-in-the-loop
/// questions and usage ride the extension framework, and the undeclared `kagent.dev/a2a/*`
/// metadata is read only here, where a wire format says what it means. Every agent-authored
/// string is carried as data: nothing reads a tool name, argument, or text as an instruction.
nonisolated enum KagentTurnEventMapper {
    /// The metadata key an agent marks a tool call or its result with.
    nonisolated static let partTypeKey = "kagent.dev/a2a/part-type"

    /// The longest tool argument or response shown, in bytes of JSON text.
    nonisolated static let maximumToolPayloadBytes = 32_768

    // MARK: - kagent metadata keys

    /// Where a message or an artifact sits on the session's timeline, as an RFC 3339 time.
    nonisolated static let timelinePositionKey = "kagent.dev/a2a/timeline-position"

    /// When the task was created, as an RFC 3339 time.
    nonisolated static let taskCreatedAtKey = "kagent.dev/a2a/task-created-at"

    /// The tokens of a whole task, on the task.
    nonisolated static let taskUsageKey = "https://kagent.dev/extensions/usage/v1"

    /// The tokens of one model call, on the artifact the call produced.
    nonisolated static let artifactUsageKey = "kagent.dev/a2a/usage"

    /// The metadata key of a text part that is the model's reasoning rather than its answer.
    nonisolated static let thoughtKey = "kagent.dev/a2a/thought"

    /// The most tokens one count is believed to hold. A larger number is not a count.
    private nonisolated static let maximumTokenCount = 1_000_000_000_000.0

    // MARK: - Human-in-the-loop extension

    /// kagent's human-in-the-loop extension: the URI a client activates, and the metadata key
    /// a pause's request and its answer are carried under.
    nonisolated static let humanInputExtensionURI = "https://kagent.dev/extensions/hitl/v1"
    nonisolated static let askUserRequestType = "ask_user_request"
    nonisolated static let askUserResponseType = "ask_user_response"
    /// kagent's built-in tool that asks. It answers its own call with a `pending` result while it
    /// waits, and with the answers once the turn resumes.
    nonisolated static let askUserToolName = "ask_user"

    // MARK: - A2UI extension

    /// The URI of the A2UI A2A extension, which names protocol version 1.0.
    nonisolated static let a2uiExtensionURI = "https://a2ui.org/a2a-extension/a2ui/v1.0"

    /// The message metadata key the renderer's capabilities ride on.
    nonisolated static let a2uiRendererCapabilitiesKey = "a2uiRendererCapabilities"

    /// The A2UI protocol version the capabilities are keyed by.
    nonisolated static let a2uiVersion = "1.0"

    /// The `metadata["mimeType"]` of a data part that holds A2UI messages.
    nonisolated static let a2uiMIMEType = "application/a2ui+json"

    /// The most A2UI messages one data part may hold; the rest are dropped.
    nonisolated static let maximumA2UIMessages = 256

    /// The most bytes of JSON one A2UI message may hold; a longer one is dropped.
    nonisolated static let maximumA2UIMessageBytes = 1_048_576

    /// The names of the messages that make and remove a surface.
    nonisolated static let createSurfaceKey = "createSurface"
    nonisolated static let deleteSurfaceKey = "deleteSurface"

    // MARK: - State and text

    /// The turn state an A2A task state reads as. The states a turn's UI distinguishes are kept;
    /// the rest fall into `.unknown`.
    static func state(_ state: A2ATaskState) -> AgentTurnState {
        switch state {
        case .submitted: .submitted
        case .working: .working
        case .completed: .completed
        case .failed: .failed
        case .canceled: .cancelled
        case .rejected: .rejected
        case .inputRequired: .inputRequired
        case .authRequired: .authRequired
        case .unspecified: .unknown
        }
    }

    /// The text parts of a message or artifact joined, with adjacent parts concatenated. What the
    /// agent thought is not part of what it said.
    static func text(of parts: [A2APart]) -> String {
        parts.reduce(into: "") { text, part in
            guard case .text(let value) = part, !isThought(part) else { return }
            text += value.text
        }
    }

    /// Whether a part is one the A2UI extension defines: a data part whose metadata names the
    /// A2UI MIME type.
    static func isA2UI(_ part: A2APart) -> Bool {
        if case .string(let mimeType)? = part.metadata["mimeType"] {
            return mimeType == a2uiMIMEType
        }
        return false
    }

    /// Whether a text part is the model's reasoning rather than its answer.
    static func isThought(_ part: A2APart) -> Bool {
        if case .bool(true)? = part.metadata[thoughtKey] { return true }
        return false
    }

    /// What the agent thought in a message or an artifact: its thought parts joined.
    static func thoughtText(of parts: [A2APart]) -> String {
        parts.reduce(into: "") { text, part in
            guard case .text(let value) = part, isThought(part) else { return }
            text += value.text
        }
    }

    /// The id an artifact's thinking is shown under, beside the artifact's own text and tools.
    /// Without a task the id stays bare, which is what a stream before its first frame keeps.
    static func thoughtID(forArtifact artifactID: String, taskID: String? = nil) -> String {
        AgentTranscriptID.thought(taskID: taskID, artifactID: artifactID)
    }

    // MARK: - Tool calls

    /// The tool calls and results among an artifact's parts, under ids scoped to `taskID`.
    static func toolActivities(in artifact: A2AArtifact, taskID: String? = nil) -> [AgentToolActivity] {
        // An artifact is one model response: its usage is that of the calls it made.
        let usage = artifactUsage(in: artifact.metadata)
        return artifact.parts.enumerated().compactMap { index, part in
            var activity = toolActivity(part, artifactID: artifact.artifactID, index: index, taskID: taskID)
            if activity?.response == nil { activity?.usage = usage }
            return activity
        }
    }

    /// The tool call or result one part of an artifact carries, or `nil` when the part is not one.
    /// The part is named by its place in the artifact, scoped to `taskID`.
    static func toolActivity(
        _ part: A2APart, artifactID: String, index: Int, taskID: String? = nil
    ) -> AgentToolActivity? {
        toolActivity(part, id: AgentTranscriptID.tool(taskID: taskID, artifactID: artifactID, index: index))
    }

    /// The tool call or result one part carries, shown under `id`, or `nil` when the part is not
    /// one. A call has no response and a result has one. kagent says which a data part is in the
    /// part's metadata; the payload holds the call itself.
    static func toolActivity(_ part: A2APart, id: String) -> AgentToolActivity? {
        guard case .data(let dataPart) = part, case .object(let fields) = dataPart.data else { return nil }
        let isResult: Bool
        switch string(dataPart.metadata[partTypeKey]) {
        case "function_call": isResult = false
        case "function_response": isResult = true
        default: return nil
        }
        guard let name = string(fields["name"]) else { return nil }
        // `ask_user` answers its call at once to say that it waits: the call has no result yet.
        if isResult, isWaitingForAnswer(name: name, response: fields["response"]) { return nil }
        return AgentToolActivity(
            id: id,
            callID: string(fields["id"]) ?? "",
            name: name,
            arguments: boundedJSON(fields[isResult ? "response" : "args"]),
            response: isResult ? boundedJSON(fields["response"]) : nil
        )
    }

    /// Whether a tool result only says that `ask_user` is waiting for the user. It is not the
    /// call's result: that arrives under the same call id once the question is answered.
    static func isWaitingForAnswer(name: String, response: A2AJSONValue?) -> Bool {
        guard name == askUserToolName, case .object(let object)? = response else { return false }
        return string(object["status"]) == "pending"
    }

    // MARK: - Times

    /// The time an agent placed a message or an artifact at.
    static func timelinePosition(in metadata: [String: A2AJSONValue]) -> Date? {
        date(metadata[timelinePositionKey])
    }

    /// An RFC 3339 time, which is how the wire carries a timestamp.
    static func date(_ value: A2AJSONValue?) -> Date? {
        guard case .string(let text)? = value, !text.isEmpty, text.utf8.count <= 64 else { return nil }
        return A2ATimestamp.date(from: text)
    }

    /// How long a turn took: from when its task was created to the time of the status that reports
    /// what the turn used. It also holds the time the turn waited and ran its tools, which makes
    /// the rate an understatement.
    static func turnSeconds(from createdAt: Date?, to reportedAt: Date?) -> Double? {
        guard let createdAt, let reportedAt else { return nil }
        let seconds = reportedAt.timeIntervalSince(createdAt)
        return seconds > 0 ? seconds : nil
    }

    /// A turn's usage with the time it took.
    static func timed(_ usage: TokenUsage?, by seconds: Double?) -> TokenUsage? {
        guard let usage, let seconds else { return usage }
        return TokenUsage(
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            totalTokens: usage.totalTokens,
            generationSeconds: seconds
        )
    }

    // MARK: - Token usage

    /// The tokens a whole task used.
    static func taskUsage(in metadata: [String: A2AJSONValue]) -> TokenUsage? {
        usage(metadata[taskUsageKey], input: "inputTokens", output: "outputTokens", total: "totalTokens")
    }

    /// The tokens of the model call that produced an artifact.
    static func artifactUsage(in metadata: [String: A2AJSONValue]) -> TokenUsage? {
        usage(
            metadata[artifactUsageKey],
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
        guard case .number(let number)? = value, number >= 0, number <= maximumTokenCount else { return nil }
        return Int(number)
    }

    // MARK: - Human-in-the-loop questions

    /// The questions a status waits on. Only an `input-required` status whose message declares the
    /// extension and carries a whole `ask_user_request` is one: a tool approval, a request with
    /// more questions than can be answered, and a pause without a payload are not.
    static func questionRequest(in status: A2ATaskStatus, taskID: String) -> KagentQuestionRequest? {
        guard status.state == .inputRequired, let message = status.message, !taskID.isEmpty,
              let request = questionRequest(in: message, taskID: taskID) else {
            return nil
        }
        return request
    }

    /// The questions a message carries, read from its human-in-the-loop payload.
    static func questionRequest(in message: A2AMessage, taskID: String) -> KagentQuestionRequest? {
        guard message.extensions.contains(humanInputExtensionURI),
              case .object(let payload)? = message.metadata[humanInputExtensionURI],
              string(payload["type"]) == askUserRequestType,
              let id = string(payload["id"]), id.utf8.count <= 256,
              case .array(let questions)? = payload["questions"],
              !questions.isEmpty, questions.count <= KagentQuestionRequest.maximumQuestions else {
            return nil
        }
        var parsed: [KagentQuestion] = []
        for value in questions {
            guard let question = question(value) else { return nil }
            parsed.append(question)
        }
        return KagentQuestionRequest(id: id, taskID: taskID, questions: parsed)
    }

    /// One question of a request. Without text there is nothing to answer.
    private static func question(_ value: A2AJSONValue) -> KagentQuestion? {
        guard case .object(let object) = value,
              let prompt = string(object["question"]),
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var choices: [String] = []
        if case .array(let list)? = object["choices"] {
            choices = list
                .compactMap { string($0) }
                .prefix(KagentQuestion.maximumChoices)
                .map { String($0.prefix(KagentQuestion.maximumChoiceLength)) }
        }
        var allowsMultiple = false
        if case .bool(let flag)? = object["multiple"] { allowsMultiple = flag }
        return KagentQuestion(
            prompt: String(prompt.prefix(KagentQuestion.maximumPromptLength)),
            choices: choices,
            allowsMultiple: allowsMultiple
        )
    }

    /// The metadata of the message that answers a request: `ask_user_response` under the
    /// extension's key, with one entry per question in the request's order.
    static func answerMetadata(requestID: String, answers: [[String]]) -> [String: A2AJSONValue] {
        let entries: [A2AJSONValue] = answers.map { answer in
            .object(["answer": .array(answer.map { .string($0) })])
        }
        let payload: [String: A2AJSONValue] = [
            "type": .string(askUserResponseType),
            "id": .string(requestID),
            "answers": .array(entries),
        ]
        return [humanInputExtensionURI: .object(payload)]
    }

    // MARK: - A2UI

    /// The `message.metadata` that advertises what this renderer supports, keyed by protocol
    /// version: `{"1.0": {"supportedCatalogIds": [...]}}`. An agent that reads no such entry
    /// for its version offers the turn no A2UI.
    static func a2uiRendererMetadata(catalogIDs: [String]) -> A2AJSONValue {
        .object([
            a2uiRendererCapabilitiesKey: .object([
                a2uiVersion: .object([
                    "supportedCatalogIds": .array(catalogIDs.map { .string($0) }),
                ]),
            ]),
        ])
    }

    /// The A2UI batches among an artifact's parts, in part order. A part whose `data` is not a
    /// list of messages, a message that is not an object or is too large, and the messages past
    /// the bound are left out; the rest of the part still applies, as the extension requires.
    static func a2uiBatches(in artifact: A2AArtifact, taskID: String? = nil) -> [A2UIBatch] {
        artifact.parts.enumerated().compactMap { index, part in
            guard isA2UI(part) else { return nil }
            let messages = a2uiMessages(in: part)
            guard !messages.isEmpty else { return nil }
            return A2UIBatch(
                id: AgentTranscriptID.a2ui(taskID: taskID, artifactID: artifact.artifactID, index: index),
                messages: messages,
                surfaceIDs: messages.compactMap { surfaceID(in: $0, named: createSurfaceKey) },
                deletedSurfaceIDs: messages.compactMap { surfaceID(in: $0, named: deleteSurfaceKey) }
            )
        }
    }

    /// The A2UI messages one part holds, as JSON ready for the surface store.
    static func a2uiMessages(in part: A2APart) -> [Data] {
        guard case .data(let dataPart) = part, case .array(let list) = dataPart.data else { return [] }
        return list.prefix(maximumA2UIMessages).compactMap { message in
            guard case .object = message else { return nil }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard let data = try? encoder.encode(message), data.count <= maximumA2UIMessageBytes else {
                return nil
            }
            return data
        }
    }

    /// The surface a message makes or removes, when it is the message `key` names and says one.
    static func surfaceID(in message: Data, named key: String) -> String? {
        guard let object = try? JSONDecoder().decode(A2AJSONValue.self, from: message),
              case .object(let fields) = object,
              case .object(let changed)? = fields[key],
              case .string(let id)? = changed["surfaceId"], !id.isEmpty else {
            return nil
        }
        return id
    }

    // MARK: - Stored transcript

    /// What one message or artifact of a task brought, with the place the agent gave it on the
    /// session's timeline.
    private struct Placed {
        let position: Date?
        var entries: [AgentTranscriptEntry]
    }

    /// The entries of one stored task, in the order the transcript shows them. The agent's user
    /// messages and its artifacts are put back in order by the timeline position each item was
    /// given; a task without those positions reads as the user's messages, then the reply.
    static func entries(for task: A2ATask) -> [AgentTranscriptEntry] {
        let request = questionRequest(in: task.status, taskID: task.id)
        let placed = inTimelineOrder(userEntries(of: task) + replyEntries(of: task, asksQuestion: request != nil))
        // The turn took as long as its task did, when the agent said when it began and reached
        // its state.
        var entries = withUsage(
            timed(
                taskUsage(in: task.metadata) ?? latestArtifactUsage(in: task.artifacts),
                by: turnSeconds(
                    from: date(task.metadata[taskCreatedAtKey]),
                    to: task.status.timestamp
                )
            ),
            on: placed.flatMap(\.entries)
        )
        if let request {
            entries.append(.questionAsked(request))
        } else {
            let state = state(task.status.state)
            if state.isTerminal, state != .completed {
                entries.append(.turnEnded(id: AgentTranscriptID.end(taskID: task.id), state: state))
            } else if state == .submitted || state == .working {
                entries.append(.turnRunning(taskID: task.id))
            }
        }
        return entries
    }

    private static func userEntries(of task: A2ATask) -> [Placed] {
        let createdAt = date(task.metadata[taskCreatedAtKey])
        var placed: [Placed] = []
        for (index, message) in task.history.enumerated() where message.role == .user {
            let text = text(of: message.parts)
            guard !text.isEmpty else { continue }
            let id = message.messageID.isEmpty
                ? AgentTranscriptID.history(taskID: task.id, index: index) : message.messageID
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
    private static func replyEntries(of task: A2ATask, asksQuestion: Bool) -> [Placed] {
        // The status is stamped when the task reached its state, which is when the reply ended.
        let endedAt = task.status.timestamp
        var placed: [Placed] = []
        let replyTexts = Set(task.artifacts.map { text(of: $0.parts) }.filter { !$0.isEmpty })
        if let message = task.status.message, message.role == .agent, !asksQuestion {
            let text = text(of: message.parts)
            // A status message that repeats an artifact is the same reply arriving twice.
            if !text.isEmpty, !replyTexts.contains(text) {
                let position = timelinePosition(in: message.metadata)
                placed.append(Placed(position: position, entries: [
                    .message(
                        id: AgentTranscriptID.status(taskID: task.id), role: .agent, text: text,
                        sentAt: position ?? endedAt
                    )
                ]))
            }
        }
        for artifact in task.artifacts where !artifact.artifactID.isEmpty {
            let position = timelinePosition(in: artifact.metadata)
            var entries: [AgentTranscriptEntry] = []
            let thought = thoughtText(of: artifact.parts)
            if !thought.isEmpty {
                entries.append(
                    .thought(id: thoughtID(forArtifact: artifact.artifactID, taskID: task.id), text: thought)
                )
            }
            let text = text(of: artifact.parts)
            if !text.isEmpty {
                entries.append(
                    .message(
                        id: AgentTranscriptID.reply(taskID: task.id, artifactID: artifact.artifactID),
                        role: .agent, text: text, sentAt: position ?? endedAt
                    )
                )
            }
            entries += toolActivities(in: artifact, taskID: task.id).map { .tool($0) }
            entries += a2uiBatches(in: artifact, taskID: task.id).map { .a2ui($0) }
            if !entries.isEmpty {
                placed.append(Placed(position: position, entries: entries))
            }
        }
        return placed
    }

    /// Sorts by the timeline when every item was placed; items placed at the same time keep the
    /// order they were read in. One item without a place leaves the order alone.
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
        _ usage: TokenUsage?, on entries: [AgentTranscriptEntry]
    ) -> [AgentTranscriptEntry] {
        guard let usage else { return entries }
        var entries = entries
        for index in entries.indices.reversed() {
            guard case .message(let id, .agent, let text, let sentAt, _) = entries[index] else { continue }
            entries[index] = .message(id: id, role: .agent, text: text, sentAt: sentAt, usage: usage)
            break
        }
        return entries
    }

    // MARK: - Private

    /// A JSON string value, or `nil` when it is absent or empty.
    static func string(_ value: A2AJSONValue?) -> String? {
        guard case .string(let text)? = value, !text.isEmpty else { return nil }
        return text
    }

    /// A JSON value as compact text, cut when it is too large to show.
    static func boundedJSON(_ value: A2AJSONValue?) -> String {
        guard let value else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        guard text.utf8.count > maximumToolPayloadBytes else { return text }
        let cut = text.prefix(maximumToolPayloadBytes / 2)
        return cut + "…"
    }
}

//
//  ScriptedA2ARepository+EventScripts.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

// MARK: - Turn scripts

/// Maps a turn scripted as the events the chat reads to the events the client delivers, by
/// building the feature models the client maps them from and running the real mappers: text and
/// thinking are artifact updates, a tool call and an A2UI batch are parts of an artifact, a
/// question is the message of an `input-required` status, and usage is artifact metadata. A
/// stream scripted this way therefore runs the same mapping the app does.
struct ScriptedTurnMapping {
    /// The context the turn was asked for; empty for a new chat's first message.
    let contextID: String
    /// The context the server names for a new chat, which its first frame carries.
    let namedContext: String?
    private var turn = A2ATurnEventMapper.Turn()
    /// The task the script named, empty until a `taskStarted` did.
    private var taskID = ""
    /// The state the task was last seen in, which is how a cut-off stream is reported.
    private var state = A2ATaskState.working

    /// The events of one scripted turn.
    mutating func events(for script: ScriptedA2ARepository.TurnScript) -> [A2ATurnEvent] {
        guard !script.agentEvents.isEmpty else { return script.events }
        var events: [A2ATurnEvent] = []
        for event in script.agentEvents { events += self.events(for: event) }
        return events
    }

    private mutating func events(for event: AgentTurnEvent) -> [A2ATurnEvent] {
        if let update = partEvents(for: event) { return update }
        return statusEvents(for: event)
    }

    /// The artifact update a scripted text, thought, tool or A2UI event arrives as.
    private mutating func partEvents(for event: AgentTurnEvent) -> [A2ATurnEvent]? {
        if case .textAppended(let id, let text) = event {
            return update(id, with: KagentTurnFixtures.textPart(text), appends: true)
        }
        if case .textReplaced(let id, let text) = event {
            return update(id, with: KagentTurnFixtures.textPart(text), appends: false)
        }
        if case .thoughtAppended(let id, let text) = event {
            return thoughtUpdate(id, text: text, appends: true)
        }
        if case .thoughtReplaced(let id, let text) = event {
            return thoughtUpdate(id, text: text, appends: false)
        }
        if case .toolCall(let activity) = event { return toolUpdate(activity, isResult: false) }
        if case .toolResult(let activity) = event { return toolUpdate(activity, isResult: true) }
        if case .a2ui(let batch) = event {
            let artifactID = Self.artifactID(of: batch.id, part: true, fallback: "a2ui")
            return update(artifactID, with: Self.a2uiPart(batch.messages), appends: true)
        }
        return nil
    }

    /// The task frame a scripted task, state, status, question, usage or end event arrives as.
    private mutating func statusEvents(for event: AgentTurnEvent) -> [A2ATurnEvent] {
        if case .taskStarted(let id, let scriptedContextID) = event {
            return started(id: id, contextID: scriptedContextID)
        }
        if case .stateChanged(let state) = event {
            self.state = Self.taskState(state) ?? self.state
            return [.stateChanged(self.state)]
        }
        if case .statusTimestamp(let date) = event { return [.statusTimestamp(date)] }
        // A question is the message of the status that parks the task; the bridge reads the
        // request back out of it.
        if case .questionAsked(let request) = event {
            return [.message(ScriptedA2AFixtures.questionMessage(for: request, contextID: namedContext ?? contextID))]
        }
        if case .usageReported(let usage) = event { return usageEvents(usage) }
        if case .finished(let state) = event { return endedEvents(state) }
        if case .failed(let error) = event { return Self.failureEvents(error) }
        return []
    }

    /// Usage rides an artifact's metadata, unless the scripted report carries a generation time,
    /// which no wire shape holds.
    private mutating func usageEvents(_ usage: TokenUsage) -> [A2ATurnEvent] {
        guard usage.generationSeconds == nil else { return [.usageReported(usage)] }
        let metadata = ScriptedA2AFixtures.usageMetadata(usage)
        let artifact = KagentTurnFixtures.artifact([], id: "usage", metadata: metadata)
        return turn.events(for: Self.update(of: artifact, appends: true, metadata: metadata)).filter {
            if case .taskStarted = $0 { return false }
            return true
        }
    }

    /// A stream that closes with the task unsettled is how the server cuts a turn off: the
    /// client reports the task in the state it was last seen in.
    private func endedEvents(_ state: AgentTurnState) -> [A2ATurnEvent] {
        if state == .interrupted { return [.stateChanged(self.state), .finished(self.state)] }
        return [.finished(Self.taskState(state) ?? .completed)]
    }

    /// A cancelled stream ends without a word; any other failure is the stream's error.
    private static func failureEvents(_ error: AgentChatError) -> [A2ATurnEvent] {
        guard let failure = a2aError(for: error) else { return [] }
        return [.failed(failure)]
    }

    /// Names the task once, as the stream's first frame does, and tells the mapper so no later
    /// frame names it again. A new chat's first message has no context to send, so the server's
    /// is the one the script wrote or the test named.
    private mutating func started(id: String, contextID scripted: String) -> [A2ATurnEvent] {
        taskID = id
        let contextID = scripted.isEmpty ? (namedContext ?? contextID) : scripted
        let snapshot = A2ATask(
            id: id, contextID: contextID,
            status: A2ATaskStatus(state: state, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
        _ = turn.events(for: snapshot)
        return [.taskStarted(id: id, contextID: contextID)]
    }

    private mutating func update(_ id: String, with part: A2APart, appends: Bool) -> [A2ATurnEvent] {
        // Before any frame named the task nothing may: the ids stay bare, as the bridge keeps them.
        let artifact = KagentTurnFixtures.artifact([part], id: id)
        return turn.events(for: Self.update(of: artifact, appends: appends, taskID: taskID))
    }

    /// The artifact update a scripted thought arrives as. The wire names a thought
    /// `<artifact>/thought`, so a script that wrote that id names the artifact; one that wrote
    /// the artifact's own id names the thought of it.
    private mutating func thoughtUpdate(_ id: String, text: String, appends: Bool) -> [A2ATurnEvent] {
        let suffix = "/thought"
        var artifactID = id.hasSuffix(suffix) ? String(id.dropLast(suffix.count)) : ""
        if artifactID.isEmpty { artifactID = Self.artifactID(of: id, part: true, fallback: "thought") }
        return update(artifactID, with: KagentTurnFixtures.thoughtPart(text), appends: appends)
    }

    private mutating func toolUpdate(_ activity: AgentToolActivity, isResult: Bool) -> [A2ATurnEvent] {
        let artifactID = Self.artifactID(of: activity.id, part: true, fallback: "tools")
        return update(artifactID, with: Self.part(of: activity, isResult: isResult), appends: true)
    }

    private static func update(
        of artifact: A2AArtifact, appends: Bool, taskID: String = "", metadata: [String: A2AJSONValue]? = nil
    ) -> A2AArtifactUpdate {
        A2AArtifactUpdate(
            taskID: taskID, contextID: "", artifact: artifact, appends: appends, isLastChunk: false,
            metadata: metadata ?? [:]
        )
    }

    /// The artifact a scripted id names, when the id follows the transcript id grammar. A part's
    /// id (`a/0` for a round of calls, `a/a2ui/1`) is read as bare first, as a part of an
    /// artifact; a reply row's as scoped first, as the artifact of a task. The other reading is
    /// tried when the first names no artifact: `artifact-1/a2ui/0` read as scoped names the
    /// artifact `a2ui`, so it is read as bare, of `artifact-1`.
    static func artifactID(of id: String, part: Bool, fallback: String = "") -> String {
        let scoped = AgentTranscriptID(id)
        let bare = AgentTranscriptID(bare: id)
        for case let parsed? in part ? [bare, scoped] : [scoped, bare] {
            if let artifactID = parsed.artifactID, !artifactID.isEmpty { return artifactID }
        }
        return fallback
    }

    /// The data part a tool call or its result is, as kagent marks and carries it.
    private static func part(of activity: AgentToolActivity, isResult: Bool) -> A2APart {
        var fields: [String: A2AJSONValue] = ["name": .string(activity.name)]
        if !activity.callID.isEmpty { fields["id"] = .string(activity.callID) }
        let payload = isResult ? activity.response ?? "" : activity.arguments
        if !payload.isEmpty { fields[isResult ? "response" : "args"] = KagentTurnFixtures.jsonValue(payload) }
        return .data(A2ADataPart(
            data: .object(fields), mediaType: "application/json",
            metadata: [KagentTurnEventMapper.partTypeKey: .string(isResult ? "function_response" : "function_call")]
        ))
    }

    /// The data part an A2UI batch is: its messages as the JSON list the extension carries.
    static func a2uiPart(_ messages: [Data]) -> A2APart {
        KagentTurnFixtures.dataPart(
            .array(messages.compactMap { try? JSONDecoder().decode(A2AJSONValue.self, from: $0) }),
            mimeType: KagentTurnEventMapper.a2uiMIMEType
        )
    }

    /// The task state a turn state reads as; `nil` for one no task is ever left in.
    static func taskState(_ state: AgentTurnState) -> A2ATaskState? {
        switch state {
        case .submitted: .submitted
        case .working: .working
        case .completed: .completed
        case .failed: .failed
        case .cancelled: .canceled
        case .rejected: .rejected
        case .inputRequired: .inputRequired
        case .authRequired: .authRequired
        case .unknown: .unspecified
        case .interrupted: nil
        }
    }

    /// The `A2AError` the chat reads as this failure, which is the error a stream ends with.
    /// `nil` for a cancelled turn, whose stream simply ends. One case per failure: a flat table.
    static func a2aError(for error: AgentChatError) -> A2AError? {
        if case .cancelled = error { return nil }
        return isRefused(error) ? refusal(of: error) : transportFailure(of: error)
    }

    /// Whether the failure is the server's answer to the request, rather than of reaching it.
    private static func isRefused(_ error: AgentChatError) -> Bool {
        switch error {
        case .unauthenticated, .permissionDenied, .notFound, .failedPrecondition, .sendNotAccepted: true
        default: false
        }
    }

    /// The `A2AError` the server answers a refused request with.
    private static func refusal(of error: AgentChatError) -> A2AError {
        switch error {
        case .unauthenticated: .authenticationRequired
        case .permissionDenied: .permissionDenied
        case .notFound: .taskNotFound
        case .failedPrecondition: .invalidParameters
        case .sendNotAccepted(let retryAfter): .sendNotAccepted(retryAfter: retryAfter)
        case .unsupportedOperation: .unsupportedOperation
        default: .unrecognisedError(code: -1)
        }
    }

    /// The `A2AError` a request that never got a usable answer fails with.
    private static func transportFailure(of error: AgentChatError) -> A2AError {
        switch error {
        case .unavailable: .transportFailure
        case .deadlineExceeded: .timedOut
        case .invalidResponse: .invalidResponse
        case .invalidConfiguration: .invalidURL
        default: .unrecognisedError(code: -1)
        }
    }
}
// MARK: - Stored scripts

/// The stored feature models the double builds from what a test scripts in the chat's own
/// vocabulary: a transcript of entries becomes the tasks it is read from, and a list of
/// contexts becomes the tasks they are grouped from.
nonisolated enum ScriptedA2AFixtures {
    /// The agent message that carries a question, as the `input-required` status of the task
    /// that asks carries it.
    static func questionMessage(for request: KagentQuestionRequest, contextID: String) -> A2AMessage {
        let questions: [A2AJSONValue] = request.questions.map { question in
            var fields: [String: A2AJSONValue] = [
                "question": .string(question.prompt),
                "choices": .array(question.choices.map { .string($0) }),
            ]
            if question.allowsMultiple { fields["multiple"] = .bool(true) }
            return .object(fields)
        }
        let payload: A2AJSONValue = .object([
            "type": .string(KagentTurnEventMapper.askUserRequestType),
            "id": .string(request.id),
            "questions": .array(questions),
        ])
        return A2AMessage(
            messageID: "question-\(request.id)", contextID: contextID, taskID: request.taskID, role: .agent,
            parts: [.data(A2ADataPart(data: payload, mediaType: "application/json", metadata: [:]))],
            metadata: [KagentTurnEventMapper.humanInputExtensionURI: payload],
            extensions: [KagentTurnEventMapper.humanInputExtensionURI], referenceTaskIDs: []
        )
    }

    /// The tasks a session's transcript is read from: one per turn, so that each turn's end is
    /// the end of a task. A turn begins with the user's message that was sent as it, so a second
    /// one after a reply is the task of the turn after. A turn ends where the script says it
    /// ended, was parked on a question, or is still running; one the script says nothing about
    /// completed. The newest task status is the activity the server reports for the session.
    static func tasks(
        for entries: [AgentTranscriptEntry], contextID: String, lastActivityAt: Date?
    ) -> [A2ATask] {
        var turns: [StoredTurn] = []
        let start = entries.compactMap(Self.sentAt).min() ?? Date(timeIntervalSince1970: 0)
        var current = StoredTurn(contextID: contextID, clock: start)
        func close() {
            turns.append(current)
            current = StoredTurn(contextID: contextID, clock: current.clock)
        }
        func closeBefore(_ entry: AgentTranscriptEntry) {
            // The user's message is what begins a turn, and so the task the server runs it as.
            if current.ends(on: entry, contextID: contextID) || current.begins(with: entry) { close() }
        }
        for entry in entries {
            closeBefore(entry)
            switch entry {
            case .message(let id, let role, let text, let sentAt, let usage):
                current.store(id: id, role: role, text: text, sentAt: sentAt, usage: usage)
            case .thought(let id, let text):
                current.add(KagentTurnFixtures.thoughtPart(text), toArtifact: artifactID(of: id, part: true))
            case .tool(let activity):
                current.add(toolPart(of: activity), toArtifact: artifactID(of: activity.id, part: true))
            case .a2ui(let batch):
                current.add(
                    ScriptedTurnMapping.a2uiPart(batch.messages),
                    toArtifact: artifactID(of: batch.id, part: true, fallback: "a2ui")
                )
            default:
                break
            }
        }
        if !current.isEmpty || turns.isEmpty { close() }
        return turns.map { $0.task(lastActivityAt: lastActivityAt) }
    }

    /// The tasks a list of contexts is grouped from: one per context, dated as the context was,
    /// whose history keeps the context's name as its first user message, which is the title the
    /// chat list gives a chat.
    static func tasks(for sessions: [A2AContextSummary]) -> [A2ATask] {
        sessions.enumerated().map { index, session in
            A2ATask(
                id: "task-\(index)-\(session.id)", contextID: session.id,
                status: A2ATaskStatus(
                    state: ScriptedTurnMapping.taskState(session.state.turnState) ?? .completed,
                    message: nil, timestamp: session.updatedAt
                ),
                artifacts: [],
                history: session.name.isEmpty ? [] : [
                    A2AMessage(messageID: "message-\(index)", contextID: session.id, taskID: "", text: session.name)
                ],
                metadata: [:]
            )
        }
    }

    // MARK: - Private

    private static func sentAt(_ entry: AgentTranscriptEntry) -> Date? {
        if case .message(_, _, _, let sentAt, _) = entry { return sentAt }
        return nil
    }

    static func usageMetadata(_ usage: TokenUsage?) -> [String: A2AJSONValue] {
        guard let usage else { return [:] }
        return [KagentTurnEventMapper.artifactUsageKey: .object([
            "promptTokenCount": .number(Double(usage.promptTokens)),
            "candidatesTokenCount": .number(Double(usage.completionTokens)),
            "totalTokenCount": .number(Double(usage.totalTokens)),
        ])]
    }

    /// The artifact a scripted reply, thought, tool or batch id names, when it follows the
    /// transcript id grammar; the fallback otherwise.
    private static func artifactID(of id: String, part: Bool, fallback: String? = nil) -> String {
        let named = ScriptedTurnMapping.artifactID(of: id, part: part)
        return named.isEmpty ? fallback ?? id : named
    }

    /// The data part a scripted tool call or its result is, as kagent marks and carries it.
    private static func toolPart(of activity: AgentToolActivity) -> A2APart {
        let isResult = activity.response != nil
        var fields: [String: A2AJSONValue] = ["name": .string(activity.name)]
        if !activity.callID.isEmpty { fields["id"] = .string(activity.callID) }
        let payload = activity.response ?? activity.arguments
        if !payload.isEmpty { fields[isResult ? "response" : "args"] = KagentTurnFixtures.jsonValue(payload) }
        return .data(A2ADataPart(
            data: .object(fields), mediaType: "application/json",
            metadata: [KagentTurnEventMapper.partTypeKey: .string(isResult ? "function_response" : "function_call")]
        ))
    }

    /// One turn of a stored transcript while it is being built.
    private struct StoredTurn {
        var id = ""
        let contextID: String
        var state = A2ATaskState.completed
        var statusMessage: A2AMessage?
        /// Where the next message of the turn goes on the session's timeline.
        var clock: Date
        var history: [A2AMessage] = []
        /// The artifacts of the turn, each under its id with the parts the script gave it in
        /// order.
        var artifacts: [A2AArtifact] = []

        init(contextID: String, clock: Date) {
            self.contextID = contextID
            self.clock = clock
        }

        /// Ends the turn on an entry that says how it ended: the turn ended, was parked on a
        /// question, or is still running. The end id names the turn's task, scoped (`<task>/end`)
        /// or as the script wrote it.
        mutating func ends(on entry: AgentTranscriptEntry, contextID: String) -> Bool {
            switch entry {
            case .turnEnded(let endID, let turnState):
                id = AgentTranscriptID(endID)?.taskID ?? endID
                state = ScriptedTurnMapping.taskState(turnState) ?? .unspecified
            case .questionAsked(let request):
                id = request.taskID
                state = .inputRequired
                statusMessage = ScriptedA2AFixtures.questionMessage(for: request, contextID: contextID)
            case .turnRunning(let runningID):
                id = runningID
                state = .working
            default:
                return false
            }
            return true
        }

        /// Whether an entry begins a turn of its own: the user's message, once this one holds
        /// something, since each message is sent as a turn.
        func begins(with entry: AgentTranscriptEntry) -> Bool {
            guard case .message(_, .user, _, _, _) = entry else { return false }
            return !isEmpty
        }

        /// Puts one scripted message in the turn: the user's in the task's history, the agent's
        /// in an artifact carrying its usage. Each takes its place in the timeline after the one
        /// before it.
        mutating func store(
            id: String, role: AgentTranscriptEntry.Role, text: String, sentAt: Date?, usage: TokenUsage?
        ) {
            // A message the script gave no time is placed nowhere on the timeline: the wire then
            // holds no time for it, and it reads back without one.
            if let sentAt, sentAt >= clock { clock = sentAt }
            let position = sentAt == nil ? [:] : KagentTurnFixtures.timeline(clock)
            if role == .user {
                history.append(A2AMessage(
                    messageID: id, contextID: contextID, taskID: "", text: text, metadata: position
                ))
            } else {
                artifacts.append(KagentTurnFixtures.artifact(
                    [KagentTurnFixtures.textPart(text)], id: ScriptedA2AFixtures.artifactID(of: id, part: false),
                    metadata: position.merging(ScriptedA2AFixtures.usageMetadata(usage)) { first, _ in first }
                ))
            }
            clock = clock.addingTimeInterval(1)
        }

        var isEmpty: Bool {
            history.isEmpty && artifacts.isEmpty && statusMessage == nil
        }

        mutating func add(_ part: A2APart, toArtifact id: String) {
            if let index = artifacts.firstIndex(where: { $0.artifactID == id }) {
                artifacts[index] = KagentTurnFixtures.artifact(artifacts[index].parts + [part], id: id)
            } else {
                artifacts.append(KagentTurnFixtures.artifact([part], id: id))
            }
        }

        func task(lastActivityAt: Date?) -> A2ATask {
            A2ATask(
                id: id, contextID: contextID,
                status: A2ATaskStatus(state: state, message: statusMessage, timestamp: lastActivityAt),
                artifacts: artifacts, history: history, metadata: [:]
            )
        }
    }
}

extension A2AContextState {
    /// The task state a scripted context's lifecycle state reads as. A context has no lifecycle on
    /// an A2A server: only a failed or a deleted one leaves a trace, as a task that ended so.
    var turnState: AgentTurnState {
        switch self {
        case .failed: .failed
        case .deleted: .cancelled
        default: .completed
        }
    }
}

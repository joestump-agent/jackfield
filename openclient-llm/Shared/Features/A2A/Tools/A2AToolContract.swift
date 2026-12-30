//
//  A2AToolContract.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AToolName
/// The four tools the A2A feature area advertises, by the name the model calls them under.
nonisolated enum A2AToolName: String, CaseIterable, Identifiable, Sendable {
    case listAgents = "list_a2a_agents"
    case callAgent = "call_a2a_agent"
    case taskStatus = "a2a_task_status"
    case cancelTask = "a2a_cancel_task"

    var id: String { rawValue }
}

// MARK: - A2AToolWaitMode
/// How `call_a2a_agent` waits for the answer. `stream` is the default.
nonisolated enum A2AToolWaitMode: String, Codable, CaseIterable, Sendable {
    case stream
    case returnValue = "return"
}

// MARK: - A2AToolTaskState
/// The task state as the tools report it. The specification's task states fold into these five.
nonisolated enum A2AToolTaskState: String, Codable, CaseIterable, Sendable {
    case working
    case inputRequired
    case completed
    case failed
    case cancelled

    init(_ state: A2ATaskState) {
        switch state {
        case .unspecified, .submitted, .working: self = .working
        case .inputRequired, .authRequired: self = .inputRequired
        case .completed: self = .completed
        case .failed, .rejected: self = .failed
        case .canceled: self = .cancelled
        }
    }

    /// Whether the task is live or waits for the user: the moments the agent chat is worth
    /// opening.
    var isOpenable: Bool {
        self == .working || self == .inputRequired
    }
}

// MARK: - A2AToolErrorInfo
/// The `error` field of a tool result: a code and a message.
nonisolated struct A2AToolErrorInfo: Codable, Equatable, Sendable {
    let code: String
    let message: String
}

// MARK: - A2AToolError
/// Why an A2A tool call stopped, before or during the network call.
nonisolated enum A2AToolError: Error, Equatable, Sendable {
    case permissionDenied
    case agentNotFound
    case notSignedIn
    case network
    case timeout
    case cancelled
    case agentReported(code: String, message: String)

    /// The code the tool result's `error` field carries.
    var code: String {
        switch self {
        case .permissionDenied: "permissionDenied"
        case .agentNotFound: "agentNotFound"
        case .notSignedIn: "notSignedIn"
        case .network: "network"
        case .timeout: "timeout"
        case .cancelled: "cancelled"
        case .agentReported(let code, _): code
        }
    }

    /// The message the tool result's `error` field carries.
    var message: String {
        switch self {
        case .permissionDenied:
            String(localized: "The permission for this agent is set to deny, so the call was not made.")
        case .agentNotFound: String(localized: "No saved agent carries this id.")
        case .notSignedIn: String(localized: "This agent needs a sign-in the user does not have.")
        case .network: String(localized: "The agent could not be reached.")
        case .timeout: String(localized: "The agent took too long to answer.")
        case .cancelled: String(localized: "The call was cancelled.")
        case .agentReported(_, let message): message
        }
    }

    /// The error as the tool result's `error` field carries it.
    var info: A2AToolErrorInfo {
        A2AToolErrorInfo(code: code, message: message)
    }
}

nonisolated extension A2AToolError {
    /// Maps an A2A protocol error onto the tool error.
    init(a2a error: A2AError) {
        switch error {
        case .authenticationRequired: self = .notSignedIn
        case .permissionDenied: self = .permissionDenied
        case .timedOut: self = .timeout
        case .transportFailure, .httpStatus, .invalidURL: self = .network
        case .taskNotFound, .taskNotCancelable, .unsupportedOperation, .contentTypeNotSupported,
             .invalidParameters, .sendNotAccepted, .protocolVersionNotSupported, .serverError,
             .unrecognisedError, .invalidResponse, .agentCardNotFound, .unsupportedInterface:
            self = .agentReported(code: Self.reportedCode(for: error), message: error.localizedDescription)
        }
    }

    /// Maps any thrown error onto the tool error, keeping cancellation as control flow.
    init(_ error: any Error) {
        if let typed = error as? A2AError {
            self = A2AToolError(a2a: typed)
            return
        }
        if error is CancellationError {
            self = .cancelled
            return
        }
        if let urlError = error as? URLError {
            self = urlError.code == .cancelled ? .cancelled : .network
            return
        }
        self = .network
    }

    /// The code an agent's own error answers with, for the `agentReported` case. Every case name
    /// is the code; an unrecognised error carries its JSON-RPC code instead.
    private static func reportedCode(for error: A2AError) -> String {
        if case .unrecognisedError(let code) = error {
            return String(code)
        }
        let name = String(describing: error)
        guard let open = name.firstIndex(of: "(") else { return name }
        return String(name[..<open])
    }
}

// MARK: - A2AToolAgentSummary
/// One agent as `list_a2a_agents` reports it.
nonisolated struct A2AToolAgentSummary: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let description: String
    let skills: [String]
    let signInRequired: Bool
    let permission: MCPToolPermission
}

nonisolated extension A2AToolAgentSummary {
    /// Maps a catalog entry onto the summary, with the permission set for the agent.
    init(entry: A2AAgentCatalogEntry, permission: MCPToolPermission) {
        id = entry.id
        name = entry.record.name
        description = entry.record.description
        skills = entry.record.skills.map { $0.name.isEmpty ? $0.id : $0.name }
        signInRequired = entry.record.authentication != .none
        self.permission = permission
    }
}

// MARK: - A2AAgentsListOutput
/// The payload of `list_a2a_agents`.
nonisolated struct A2AAgentsListOutput: Codable, Equatable, Sendable {
    let agents: [A2AToolAgentSummary]
}

// MARK: - A2ACallAgentInput
/// The input of `call_a2a_agent`. `wait` reads as `stream` when the call leaves it out.
nonisolated struct A2ACallAgentInput: Codable, Equatable, Sendable {
    let agentId: String
    let message: String
    let contextId: String?
    let taskId: String?
    let wait: A2AToolWaitMode
    let timeoutSeconds: Int?

    init(
        agentId: String,
        message: String,
        contextId: String? = nil,
        taskId: String? = nil,
        wait: A2AToolWaitMode = .stream,
        timeoutSeconds: Int? = nil
    ) {
        self.agentId = agentId
        self.message = message
        self.contextId = contextId
        self.taskId = taskId
        self.wait = wait
        self.timeoutSeconds = timeoutSeconds
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agentId = try container.decode(String.self, forKey: .agentId)
        message = try container.decode(String.self, forKey: .message)
        contextId = try container.decodeIfPresent(String.self, forKey: .contextId)
        taskId = try container.decodeIfPresent(String.self, forKey: .taskId)
        wait = try container.decodeIfPresent(A2AToolWaitMode.self, forKey: .wait) ?? .stream
        timeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds)
    }
}

// MARK: - A2ATaskInput
/// The input shared by `a2a_task_status` and `a2a_cancel_task`.
nonisolated struct A2ATaskInput: Codable, Equatable, Sendable {
    let taskId: String
    let contextId: String?

    init(taskId: String, contextId: String? = nil) {
        self.taskId = taskId
        self.contextId = contextId
    }
}

// MARK: - A2ACancelTaskOutput
/// The output of `a2a_cancel_task`: whether the stop landed, and the state the task is in. A task
/// that had already reached a terminal state answers `cancelled: false` with the state it finished
/// in.
nonisolated struct A2ACancelTaskOutput: Codable, Equatable, Sendable {
    let cancelled: Bool
    let state: A2AToolTaskState

    init(task: A2ATask) {
        cancelled = task.status.state == .canceled
        state = A2AToolTaskState(task.status.state)
    }
}

// MARK: - A2AToolArtifact
/// One artifact of a task, as the tools report it.
nonisolated struct A2AToolArtifact: Codable, Equatable, Sendable {
    let artifactId: String
    let name: String
    let text: String
    let files: [A2AToolFile]
}

nonisolated extension A2AToolArtifact {
    /// Maps a task's artifact onto the tool's artifact.
    init(artifact: A2AArtifact) {
        artifactId = artifact.artifactID
        name = artifact.name
        text = KagentTurnEventMapper.text(of: artifact.parts)
        files = artifact.parts.compactMap { part in
            guard case .file(let file) = part else { return nil }
            switch file.content {
            case .url(let url):
                return A2AToolFile(
                    filename: file.filename, mediaType: file.mediaType, url: url, base64: nil
                )
            case .bytes(let data):
                return A2AToolFile(
                    filename: file.filename, mediaType: file.mediaType, url: nil,
                    base64: data.base64EncodedString()
                )
            }
        }
    }
}

// MARK: - A2AToolFile
/// A file an artifact carries, by URL or as inline bytes.
nonisolated struct A2AToolFile: Codable, Equatable, Sendable {
    let filename: String
    let mediaType: String
    let url: String?
    let base64: String?
}

// MARK: - A2AToolA2UIBatch
/// An A2UI batch among a task's artifacts, as the tools report it. Each message is carried as its
/// JSON text.
nonisolated struct A2AToolA2UIBatch: Codable, Equatable, Sendable {
    let id: String
    let messages: [String]
    let surfaceIDs: [String]
    let deletedSurfaceIDs: [String]
}

nonisolated extension A2AToolA2UIBatch {
    /// Maps an A2UI batch onto the tool's batch.
    init(batch: A2UIBatch) {
        id = batch.id
        messages = batch.messages.map { String(bytes: $0, encoding: .utf8) ?? "" }
        surfaceIDs = batch.surfaceIDs
        deletedSurfaceIDs = batch.deletedSurfaceIDs
    }
}

// MARK: - A2AToolQuestion
/// One question an agent asked with its human-in-the-loop extension.
nonisolated struct A2AToolQuestion: Codable, Equatable, Sendable {
    let prompt: String
    let choices: [String]
    let allowsMultiple: Bool
}

nonisolated extension A2AToolQuestion {
    /// Maps a kagent question onto the tool's question.
    init(question: KagentQuestion) {
        prompt = question.prompt
        choices = question.choices
        allowsMultiple = question.allowsMultiple
    }
}

// MARK: - A2AToolInputRequired
/// The questions a task waits on when it is in the input-required state.
nonisolated struct A2AToolInputRequired: Codable, Equatable, Sendable {
    let requestId: String
    let questions: [A2AToolQuestion]
}

nonisolated extension A2AToolInputRequired {
    /// Maps a question request onto the tool's input-required payload.
    init(request: KagentQuestionRequest) {
        requestId = request.id
        questions = request.questions.map(A2AToolQuestion.init(question:))
    }
}

// MARK: - A2AToolResult
/// The output of `call_a2a_agent` and `a2a_task_status`.
nonisolated struct A2AToolResult: Codable, Equatable, Sendable {
    let taskId: String
    let contextId: String?
    let state: A2AToolTaskState
    let finalResponse: String?
    let artifacts: [A2AToolArtifact]
    let a2uiSurfaces: [A2AToolA2UIBatch]
    let inputRequired: A2AToolInputRequired?
    let openInAgentChat: Bool
    let error: A2AToolErrorInfo?
}

nonisolated extension A2AToolResult {
    /// Maps a task as it stands onto the tool result.
    init(task: A2ATask) {
        taskId = task.id
        contextId = task.contextID.isEmpty ? nil : task.contextID
        state = A2AToolTaskState(task.status.state)
        let artifactText = task.artifacts
            .map { KagentTurnEventMapper.text(of: $0.parts) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
        let statusText = task.status.message?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidateTexts = [artifactText, statusText]
        finalResponse = candidateTexts.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        artifacts = task.artifacts.map(A2AToolArtifact.init(artifact:))
        a2uiSurfaces = task.artifacts
            .flatMap { KagentTurnEventMapper.a2uiBatches(in: $0) }
            .map(A2AToolA2UIBatch.init(batch:))
        inputRequired = A2ATurnEventMapper.questionRequest(in: task.status, taskID: task.id)
            .map(A2AToolInputRequired.init(request:))
        openInAgentChat = A2AToolTaskState(task.status.state).isOpenable
        error = nil
    }

    /// Folds a turn's events, as `A2ATurnEventMapper` produces them, into the tool result.
    static func fold(_ events: [A2ATurnEvent]) -> A2AToolResult {
        var turn = FoldedTurn()
        for event in events {
            turn.note(event)
        }
        return turn.makeResult()
    }

    /// The result of a call that failed before or outside a turn, such as a refused permission,
    /// an unknown agent, or a send the transport could not deliver.
    init(error: any Error, taskId: String = "", contextId: String? = nil) {
        let toolError = error as? A2AToolError ?? A2AToolError(error)
        self.init(
            taskId: taskId,
            contextId: contextId,
            state: toolError == .cancelled ? .cancelled : .failed,
            finalResponse: nil,
            artifacts: [],
            a2uiSurfaces: [],
            inputRequired: nil,
            openInAgentChat: false,
            error: toolError.info
        )
    }
}

/// The state a folded turn accumulates while its events arrive, and the result it makes at the end.
private nonisolated struct FoldedTurn {
    var taskID = ""
    var contextID: String?
    var state = A2AToolTaskState.working
    var artifactOrder: [String] = []
    var artifactText: [String: String] = [:]
    var artifactFiles: [String: [A2AToolFile]] = [:]
    var messageTexts: [String] = []
    var surfaces: [A2AToolA2UIBatch] = []
    var inputRequired: A2AToolInputRequired?
    var error: A2AToolErrorInfo?

    mutating func note(_ event: A2ATurnEvent) {
        switch event {
        case .taskStarted(let id, let context):
            taskID = id
            contextID = context.isEmpty ? nil : context
        case .stateChanged(let taskState), .finished(let taskState):
            state = A2AToolTaskState(taskState)
        case .statusTimestamp, .usageReported, .toolCall, .toolResult:
            break
        case .textAppended(let id, let text), .thoughtAppended(let id, let text):
            record(id, text, appending: true)
        case .textReplaced(let id, let text), .thoughtReplaced(let id, let text):
            record(id, text, appending: false)
        case .a2ui(let batch):
            surfaces.append(A2AToolA2UIBatch(batch: batch))
        case .part(let id, let part):
            let base = noteArtifact(id)
            artifactFiles[base, default: []].append(contentsOf: Self.files(in: part))
        case .message(let message):
            messageTexts.append(message.text.trimmingCharacters(in: .whitespacesAndNewlines))
        case .questionAsked(let request):
            inputRequired = A2AToolInputRequired(request: request)
        case .failed(let failure):
            error = A2AToolError(a2a: failure).info
            state = .failed
        }
    }

    func makeResult() -> A2AToolResult {
        let artifacts = artifactOrder.map { base in
            A2AToolArtifact(
                artifactId: base, name: "", text: artifactText[base] ?? "",
                files: artifactFiles[base] ?? []
            )
        }
        let finalResponse = (artifactOrder.map { artifactText[$0] ?? "" } + messageTexts)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return A2AToolResult(
            taskId: taskID,
            contextId: contextID,
            state: state,
            finalResponse: finalResponse.isEmpty ? nil : finalResponse,
            artifacts: artifacts,
            a2uiSurfaces: surfaces,
            inputRequired: inputRequired,
            openInAgentChat: state.isOpenable,
            error: error
        )
    }

    // MARK: - Private
    private mutating func noteArtifact(_ id: String) -> String {
        let base = Self.baseArtifactID(for: id)
        if !artifactOrder.contains(base) { artifactOrder.append(base) }
        return base
    }

    private mutating func record(_ id: String, _ text: String, appending: Bool) {
        let base = noteArtifact(id)
        if appending, let existing = artifactText[base] {
            artifactText[base] = existing + text
        } else {
            artifactText[base] = text
        }
    }

    private static func files(in part: A2APart) -> [A2AToolFile] {
        guard case .file(let file) = part else { return [] }
        switch file.content {
        case .url(let url):
            return [A2AToolFile(filename: file.filename, mediaType: file.mediaType, url: url, base64: nil)]
        case .bytes(let data):
            return [
                A2AToolFile(
                    filename: file.filename, mediaType: file.mediaType, url: nil,
                    base64: data.base64EncodedString()
                )
            ]
        }
    }

    private static func baseArtifactID(for id: String) -> String {
        var base = id
        if let hash = base.firstIndex(of: "#") {
            base = String(base[..<hash])
        }
        if base.hasSuffix("/thought") {
            base = String(base.dropLast("/thought".count))
        }
        return base
    }
}

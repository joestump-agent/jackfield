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
    /// The call's arguments do not match the tool's input. `argument` names the offending one.
    case invalidArguments(argument: String?)
    case network
    case timeout
    case cancelled
    case agentReported(code: String, message: String)
    /// The app itself could not carry out the call.
    case internalError

    /// The code the tool result's `error` field carries.
    var code: String {
        switch self {
        case .permissionDenied: "permissionDenied"
        case .agentNotFound: "agentNotFound"
        case .notSignedIn: "notSignedIn"
        case .invalidArguments: "invalidArguments"
        case .network: "network"
        case .timeout: "timeout"
        case .cancelled: "cancelled"
        case .agentReported(let code, _): code
        case .internalError: "internalError"
        }
    }

    /// The message the tool result's `error` field carries.
    var message: String {
        switch self {
        case .permissionDenied:
            String(localized: "The permission to call this agent was denied, so the call was not made.")
        case .agentNotFound: String(localized: "No saved agent carries this id.")
        case .notSignedIn: String(localized: "This agent needs a sign-in the user does not have.")
        case .invalidArguments(let argument?):
            String(localized: "The argument \(argument) is missing or not valid, so the call was not made.")
        case .invalidArguments(nil):
            String(localized: "The arguments are not a valid JSON object, so the call was not made.")
        case .network: String(localized: "The agent could not be reached.")
        case .timeout: String(localized: "The agent took too long to answer.")
        case .cancelled: String(localized: "The call was cancelled.")
        case .agentReported(_, let message): message
        case .internalError: String(localized: "The app could not complete the call.")
        }
    }

    /// The error as the tool result's `error` field carries it.
    var info: A2AToolErrorInfo {
        A2AToolErrorInfo(code: code, message: message)
    }
}

nonisolated extension A2AToolError {
    /// Maps an A2A protocol error onto the tool error. The agent's own refusal (HTTP 403) is
    /// reported as the agent's: `permissionDenied` is the user's decision, made before any call.
    init(a2a error: A2AError) {
        switch error {
        case .authenticationRequired: self = .notSignedIn
        case .timedOut: self = .timeout
        case .transportFailure, .httpStatus, .invalidURL: self = .network
        case .permissionDenied, .taskNotFound, .taskNotCancelable, .unsupportedOperation,
             .contentTypeNotSupported, .invalidParameters, .sendNotAccepted, .protocolVersionNotSupported,
             .serverError, .unrecognisedError, .invalidResponse, .agentCardNotFound, .unsupportedInterface:
            self = .agentReported(code: Self.reportedCode(for: error), message: error.localizedDescription)
        }
    }

    /// Maps any thrown error onto the tool error, keeping cancellation as control flow. The A2A
    /// client answers a response it cannot read with an `A2AError`, so a decoding error here is
    /// always the tool's own arguments, and an error of no known kind never came from the network.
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
        if let decodingError = error as? DecodingError {
            self = .invalidArguments(argument: Self.argument(of: decodingError))
            return
        }
        self = .internalError
    }

    /// The top-level argument a decoding error is about, or `nil` when the arguments as a whole
    /// could not be read.
    private static func argument(of error: DecodingError) -> String? {
        switch error {
        case .keyNotFound(let key, let context): context.codingPath.first?.stringValue ?? key.stringValue
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            context.codingPath.first?.stringValue
        @unknown default: nil
        }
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
/// The input of `call_a2a_agent`. `wait` reads as `stream` when the call leaves it out. A blank
/// required string and a wait of no time are refused while decoding.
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
        agentId = try container.decodeNonBlank(forKey: .agentId)
        message = try container.decodeNonBlank(forKey: .message)
        contextId = try container.decodeIfPresent(String.self, forKey: .contextId)
        taskId = try container.decodeIfPresent(String.self, forKey: .taskId)
        wait = try container.decodeIfPresent(A2AToolWaitMode.self, forKey: .wait) ?? .stream
        timeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds)
        if let timeoutSeconds, timeoutSeconds <= 0 {
            throw DecodingError.dataCorruptedError(
                forKey: .timeoutSeconds, in: container, debugDescription: "The wait must be positive."
            )
        }
    }
}

private nonisolated extension KeyedDecodingContainer {
    /// A required string that must hold more than whitespace.
    func decodeNonBlank(forKey key: Key) throws -> String {
        let value = try decode(String.self, forKey: key)
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: self, debugDescription: "The value must not be blank."
            )
        }
        return value
    }
}

// MARK: - A2AToolRequest
/// What a tool is about to ask of an agent, as the user is told when the permission is `ask`.
nonisolated enum A2AToolRequest: Equatable, Sendable {
    case call(A2ACallAgentInput)
    case readTask(id: String)
    case cancelTask(id: String)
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

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        taskId = try container.decodeNonBlank(forKey: .taskId)
        contextId = try container.decodeIfPresent(String.self, forKey: .contextId)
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
/// One artifact of a task, as the tools report it. The agent's reasoning, its tool calls, and its
/// A2UI messages are not part of what it produced and are left out.
nonisolated struct A2AToolArtifact: Codable, Equatable, Sendable {
    let artifactId: String
    let name: String
    let text: String
    let files: [A2AToolFile]
    /// The artifact's structured data parts, each as its JSON text.
    let data: [String]
}

nonisolated extension A2AToolArtifact {
    /// Maps a task's artifact onto the tool's artifact.
    init(artifact: A2AArtifact) {
        self.init(
            artifactId: artifact.artifactID,
            name: artifact.name,
            text: KagentTurnEventMapper.text(of: artifact.parts),
            parts: artifact.parts
        )
    }

    /// An artifact with this text, and the files and data among these parts.
    init(artifactId: String, name: String, text: String, parts: [A2APart]) {
        self.artifactId = artifactId
        self.name = name
        self.text = text
        files = parts.compactMap { part in
            guard case .file(let file) = part else { return nil }
            return A2AToolFile(file: file)
        }
        data = parts.compactMap { part in
            guard case .data(let value) = part, !KagentTurnEventMapper.isA2UI(part),
                  part.metadata[KagentTurnEventMapper.partTypeKey] == nil else { return nil }
            return KagentTurnEventMapper.boundedJSON(value.data)
        }
    }

    /// Whether there is nothing to report: an artifact of only reasoning, tool calls, or A2UI.
    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty && data.isEmpty
    }
}

// MARK: - A2AToolFile
/// A file an artifact carries, by URL or as inline bytes. One with neither was too large to carry.
nonisolated struct A2AToolFile: Codable, Equatable, Sendable {
    let filename: String
    let mediaType: String
    let url: String?
    let base64: String?
}

nonisolated extension A2AToolFile {
    /// The most inline bytes a result carries. A larger file is named without its content, which
    /// would only fill the model's context.
    static let maximumInlineBytes = 8 * 1_024

    /// Maps a file part onto the tool's file.
    init(file: A2AFilePart) {
        filename = file.filename
        mediaType = file.mediaType
        switch file.content {
        case .url(let value):
            url = value
            base64 = nil
        case .bytes(let value):
            url = nil
            base64 = value.count <= Self.maximumInlineBytes ? value.base64EncodedString() : nil
        }
    }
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

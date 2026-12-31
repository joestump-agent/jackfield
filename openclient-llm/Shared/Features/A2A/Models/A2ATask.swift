//
//  A2ATask.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import Synchronization

// MARK: - A2ATaskState

/// The lifecycle state of an A2A task, as the specification defines it. No state outside this
/// list exists in the specification; a value this build does not know decodes as `.unspecified`.
nonisolated enum A2ATaskState: Equatable, Sendable {
    /// The specification's unspecified value, also used for a state this build does not know.
    case unspecified
    case submitted
    case working
    case completed
    case failed
    case canceled
    /// The agent stopped and waits for the user to answer or approve something.
    case inputRequired
    /// The agent stopped and waits for the user to sign in to something it uses.
    case authRequired
    case rejected

    /// The `TASK_STATE_*` name the JSON bindings carry.
    nonisolated static let wireNames: [A2ATaskState: String] = [
        .unspecified: "TASK_STATE_UNSPECIFIED",
        .submitted: "TASK_STATE_SUBMITTED",
        .working: "TASK_STATE_WORKING",
        .completed: "TASK_STATE_COMPLETED",
        .failed: "TASK_STATE_FAILED",
        .canceled: "TASK_STATE_CANCELED",
        .inputRequired: "TASK_STATE_INPUT_REQUIRED",
        .rejected: "TASK_STATE_REJECTED",
        .authRequired: "TASK_STATE_AUTH_REQUIRED"
    ]

    init(wireName: String) {
        self = Self.wireNames.first(where: { $0.value == wireName })?.key ?? .unspecified
    }

    var wireName: String {
        Self.wireNames[self] ?? Self.wireNames[.unspecified] ?? ""
    }

    /// A state after which the task never changes: the specification's terminal states.
    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .canceled, .rejected: true
        case .unspecified, .submitted, .working, .inputRequired, .authRequired: false
        }
    }

    /// Whether the task stopped waiting on the user rather than running.
    var isWaitingForUser: Bool {
        self == .inputRequired || self == .authRequired
    }

    /// Whether the agent has the task, or holds it queued: the run is going on.
    var isRunning: Bool {
        self == .submitted || self == .working
    }

    /// Whether the task is terminal or waits for the user: nothing more arrives for it until the
    /// user sends another message. The specification's streams end on a terminal state, and a
    /// turn in Jackfield ends on a waiting one too.
    var isSettled: Bool {
        isTerminal || isWaitingForUser
    }
}

// MARK: - A2ARole

/// The sender of a message.
nonisolated enum A2ARole: Equatable, Sendable {
    case unspecified
    case user
    case agent

    init(wireName: String) {
        switch wireName {
        case "ROLE_USER": self = .user
        case "ROLE_AGENT": self = .agent
        default: self = .unspecified
        }
    }

    var wireName: String {
        switch self {
        case .unspecified: "ROLE_UNSPECIFIED"
        case .user: "ROLE_USER"
        case .agent: "ROLE_AGENT"
        }
    }
}

// MARK: - A2ATextPart

nonisolated struct A2ATextPart: Equatable, Sendable {
    let text: String
    let mediaType: String
    let metadata: [String: A2AJSONValue]
}

// MARK: - A2AFilePart

/// A file an agent returned or was sent, by reference or inline.
nonisolated struct A2AFilePart: Equatable, Sendable {
    nonisolated enum Content: Equatable, Sendable {
        /// The file's bytes, as the base64 `raw` field carried them.
        case bytes(Data)
        /// A URL pointing to the file's content. It is agent-authored: it is shown and opened
        /// only as the feature that owns it decides, never fetched on the agent's say-so alone.
        case url(String)
    }

    let content: Content
    let filename: String
    let mediaType: String
    let metadata: [String: A2AJSONValue]
}

// MARK: - A2ADataPart

/// Structured data an agent returned, for an extension or a client that reads it.
nonisolated struct A2ADataPart: Equatable, Sendable {
    let data: A2AJSONValue
    let mediaType: String
    let metadata: [String: A2AJSONValue]
}

// MARK: - A2APart

/// One section of a message's or an artifact's content.
nonisolated enum A2APart: Equatable, Sendable {
    case text(A2ATextPart)
    case file(A2AFilePart)
    case data(A2ADataPart)

    var text: String? {
        guard case .text(let part) = self else { return nil }
        return part.text
    }

    /// The metadata every kind of part may carry.
    var metadata: [String: A2AJSONValue] {
        switch self {
        case .text(let part): part.metadata
        case .file(let part): part.metadata
        case .data(let part): part.metadata
        }
    }
}

// MARK: - A2AMessage

/// One unit of communication between client and agent.
nonisolated struct A2AMessage: Equatable, Sendable {
    /// The id the message's creator gave it.
    let messageID: String
    /// The context, the collection of interactions the message belongs to. A chat's session.
    let contextID: String
    /// The task the message continues, empty for a message that opens one.
    let taskID: String
    let role: A2ARole
    let parts: [A2APart]
    let metadata: [String: A2AJSONValue]
    /// The URIs of the extensions the message uses.
    let extensions: [String]
    let referenceTaskIDs: [String]

    /// A user message of plain text, as a turn is sent as.
    /// - parameter messageID: Chosen by the caller, so it can recognise the message later.
    init(
        messageID: String, contextID: String, taskID: String = "", text: String,
        metadata: [String: A2AJSONValue] = [:], extensions: [String] = []
    ) {
        self.messageID = messageID
        self.contextID = contextID
        self.taskID = taskID
        role = .user
        parts = [.text(A2ATextPart(text: text, mediaType: "text/plain", metadata: [:]))]
        self.metadata = metadata
        self.extensions = extensions
        referenceTaskIDs = []
    }

    init(
        messageID: String, contextID: String, taskID: String, role: A2ARole, parts: [A2APart],
        metadata: [String: A2AJSONValue], extensions: [String], referenceTaskIDs: [String]
    ) {
        self.messageID = messageID
        self.contextID = contextID
        self.taskID = taskID
        self.role = role
        self.parts = parts
        self.metadata = metadata
        self.extensions = extensions
        self.referenceTaskIDs = referenceTaskIDs
    }

    /// The text of the message's text parts, in order.
    var text: String {
        parts.compactMap(\.text).joined()
    }
}

// MARK: - A2AArtifact

/// A task's output.
nonisolated struct A2AArtifact: Equatable, Sendable {
    /// Unique within its task.
    let artifactID: String
    let name: String
    let description: String
    let parts: [A2APart]
    let metadata: [String: A2AJSONValue]
    let extensions: [String]
}

// MARK: - A2ATaskStatus

nonisolated struct A2ATaskStatus: Equatable, Sendable {
    let state: A2ATaskState
    /// A message the agent attached to the state, such as a progress note.
    let message: A2AMessage?
    /// When the server recorded the state.
    let timestamp: Date?
}

// MARK: - A2ATask

/// The core unit of action: one run an agent makes for a message, or for several in a context.
nonisolated struct A2ATask: Equatable, Sendable {
    /// Generated by the server.
    let id: String
    let contextID: String
    let status: A2ATaskStatus
    let artifacts: [A2AArtifact]
    /// The messages of the task, oldest first, when the server was asked for history.
    let history: [A2AMessage]
    let metadata: [String: A2AJSONValue]

    /// The artifact with this id.
    func artifact(id: String) -> A2AArtifact? {
        artifacts.first { $0.artifactID == id }
    }
}

// MARK: - A2AArtifactUpdate

/// An artifact an agent added to or extended during a stream.
nonisolated struct A2AArtifactUpdate: Equatable, Sendable {
    let taskID: String
    let contextID: String
    let artifact: A2AArtifact
    /// Whether the artifact's content continues an earlier one with the same id.
    let appends: Bool
    /// Whether this is the last piece of the artifact.
    let isLastChunk: Bool
    let metadata: [String: A2AJSONValue]
}

// MARK: - A2ASendRequest

/// A message sent to an agent, with what the client asks of the answer.
nonisolated struct A2ASendRequest: Equatable, Sendable {
    nonisolated struct Configuration: Equatable, Sendable {
        /// The media types the client can take in a reply, empty for no constraint.
        var acceptedOutputModes: [String] = []
        /// Whether the agent answers as soon as it has the task, rather than when the task
        /// settles. It has no effect on a streaming send.
        var returnImmediately = false
    }

    var message: A2AMessage
    var configuration = Configuration()
    var metadata: [String: A2AJSONValue] = [:]

    init(_ message: A2AMessage, configuration: Configuration = Configuration()) {
        self.message = message
        self.configuration = configuration
    }
}

// MARK: - A2ASendResult

/// What `SendMessage` answered: a task that tracks the work, or a direct reply.
nonisolated enum A2ASendResult: Equatable, Sendable {
    case task(A2ATask)
    case message(A2AMessage)
}

// MARK: - A2ATaskQuery

/// How `ListTasks` is narrowed.
nonisolated struct A2ATaskQuery: Equatable, Sendable {
    /// Only the tasks of this context; every task of the caller when empty.
    var contextID = ""
    /// Only the tasks in this state; every state when `nil`.
    var status: A2ATaskState?
    /// The most tasks asked for per page.
    var pageSize = 100
    /// How many of each task's recent messages come back; `nil` leaves it to the server.
    var historyLength: Int?
    /// Only the tasks whose status changed after this time.
    var statusTimestampAfter: Date?
    var includeArtifacts = true

    init() {}
}

// MARK: - A2ATimestamp

/// The ISO 8601 form the JSON bindings carry times in: UTC, with a `Z`, with or without a
/// fraction of a second.
nonisolated enum A2ATimestamp {
    /// One reader for every time on the wire: making a formatter costs far more than reading with
    /// it, and a transcript holds a time per message. The formatters are used under the lock only.
    nonisolated private struct Reader {
        let plain = ISO8601DateFormatter()
        let fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions.insert(.withFractionalSeconds)
            return formatter
        }()
    }

    private static let reader = Mutex(Reader())

    static func date(from wire: String) -> Date? {
        reader.withLock { $0.plain.date(from: wire) ?? $0.fractional.date(from: wire) }
    }

    static func wireString(from date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}

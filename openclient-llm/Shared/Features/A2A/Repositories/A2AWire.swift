//
//  A2AWire.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - A2AWireFailure

/// A JSON-RPC error object.
nonisolated struct A2AWireFailure: Decodable, Sendable {
    /// `error.message` and `error.data` are the server's and are deliberately not read.
    let code: Int
}

// MARK: - A2AWire

/// The JSON of the JSON-RPC binding (specification section 9): camelCase field names, states and
/// roles as their `TASK_STATE_*` and `ROLE_*` names. These types are the binding's and stay
/// between `A2AAPIClient` and the repository's mapping; nothing above the repository sees them.
nonisolated enum A2AWire {
    /// A JSON-RPC 2.0 request. The id is chosen per request, so the answer can be told apart.
    struct Request<Parameters: Encodable & Sendable>: Encodable, Sendable {
        let jsonrpc = "2.0"
        let id: String
        let method: String
        let params: Parameters
    }

    /// A JSON-RPC 2.0 response, successful or not.
    struct Response<Result: Decodable & Sendable>: Decodable, Sendable {
        let jsonrpc: String?
        let id: A2AJSONValue?
        let result: Result?
        let error: A2AWireFailure?
    }

    // MARK: Data model

    struct Task: Decodable, Equatable, Sendable {
        let id: String
        let contextId: String?
        let status: TaskStatus
        let artifacts: [Artifact]?
        let history: [Message]?
        let metadata: [String: A2AJSONValue]?
    }

    struct TaskStatus: Decodable, Equatable, Sendable {
        let state: String
        let message: Message?
        let timestamp: String?
    }

    struct Message: Codable, Equatable, Sendable {
        let messageId: String
        var contextId: String?
        var taskId: String?
        let role: String
        let parts: [Part]
        var metadata: [String: A2AJSONValue]?
        var extensions: [String]?
        var referenceTaskIds: [String]?
    }

    struct Part: Codable, Equatable, Sendable {
        var text: String?
        /// A file's bytes as base64.
        var raw: String?
        var url: String?
        var data: A2AJSONValue?
        var metadata: [String: A2AJSONValue]?
        var filename: String?
        var mediaType: String?
    }

    struct Artifact: Codable, Equatable, Sendable {
        let artifactId: String
        var name: String?
        var description: String?
        let parts: [Part]
        var metadata: [String: A2AJSONValue]?
        var extensions: [String]?
    }

    struct StatusUpdate: Decodable, Equatable, Sendable {
        let taskId: String
        let contextId: String?
        let status: TaskStatus
        let metadata: [String: A2AJSONValue]?
    }

    struct ArtifactUpdate: Decodable, Equatable, Sendable {
        let taskId: String
        let contextId: String?
        let artifact: Artifact
        var append: Bool?
        var lastChunk: Bool?
        let metadata: [String: A2AJSONValue]?
    }

    // MARK: Method parameters

    struct SendParameters: Encodable, Sendable {
        var tenant: String?
        let message: Message
        var configuration: SendConfiguration?
        var metadata: [String: A2AJSONValue]?
    }

    struct SendConfiguration: Encodable, Sendable {
        var acceptedOutputModes: [String]?
        var returnImmediately: Bool?
    }

    struct TaskParameters: Encodable, Sendable {
        var tenant: String?
        let id: String
        var historyLength: Int?
    }

    struct SubscribeParameters: Encodable, Sendable {
        var tenant: String?
        let id: String
    }

    struct ListTasksParameters: Encodable, Sendable {
        var tenant: String?
        var contextId: String?
        var status: String?
        var pageSize: Int?
        var pageToken: String?
        var historyLength: Int?
        /// ISO 8601, UTC.
        var statusTimestampAfter: String?
        var includeArtifacts: Bool?
    }

    // MARK: Results

    /// `SendMessage` answers a task or a direct message.
    struct SendResult: Decodable, Equatable, Sendable {
        let task: Task?
        let message: Message?
    }

    /// One event of a stream: a task, a message, or an update of one of them.
    struct StreamResult: Decodable, Equatable, Sendable {
        let task: Task?
        let message: Message?
        let statusUpdate: StatusUpdate?
        let artifactUpdate: ArtifactUpdate?
    }

    struct ListTasksResult: Decodable, Equatable, Sendable {
        let tasks: [Task]?
        let nextPageToken: String?
    }
}

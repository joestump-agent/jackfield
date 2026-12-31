//
//  A2AWire.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - A2AWireFailure

/// A JSON-RPC error object. `error.message` is the server's and is deliberately not read, and
/// neither is anything of `error.data` beyond the refusal it types.
nonisolated struct A2AWireFailure: Decodable, Sendable {
    // MARK: - Properties

    /// What the failure means to the app.
    let error: A2AError

    private enum CodingKeys: String, CodingKey {
        case code
        case data
    }

    private static let errorDomain = "a2a-protocol.org"
    private static let sendNotAcceptedReason = "KAGENT_SEND_NOT_ACCEPTED"

    // MARK: - Init

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let code = try container.decode(Int.self, forKey: .code)
        // The detail only refines what the code says, so it is read under that code alone, and
        // one that cannot be read is no failure of its own.
        let refusal: A2AError?
        if code == -32004 {
            let data = (try? container.decodeIfPresent(A2AJSONValue.self, forKey: .data)) ?? nil
            refusal = Self.refusal(in: data)
        } else {
            refusal = nil
        }
        error = refusal ?? A2AError(jsonRPCCode: code)
    }

    // MARK: - Private

    /// The refusal of a send that may be asked again, which kagent answers under the code of an
    /// unsupported operation and tells apart only by the `ErrorInfo` detail beside it.
    private static func refusal(in data: A2AJSONValue?) -> A2AError? {
        let details: [A2AJSONValue]
        switch data {
        case .array(let values)?: details = values
        case .object?: details = data.map { [$0] } ?? []
        default: return nil
        }
        for case .object(let detail) in details {
            guard detail["domain"] == .string(errorDomain), case .object(let metadata)? = detail["metadata"],
                  metadata["reason"] == .string(sendNotAcceptedReason) else { continue }
            return .sendNotAccepted(retryAfter: retryAfter(in: metadata))
        }
        return nil
    }

    /// The pause the refusal asks for, in seconds. `ErrorInfo` metadata holds strings only.
    private static func retryAfter(in metadata: [String: A2AJSONValue]) -> TimeInterval? {
        guard case .string(let text)? = metadata["retryAfterMs"], let milliseconds = Int(text), milliseconds > 0 else {
            return nil
        }
        return TimeInterval(milliseconds) / 1000
    }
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

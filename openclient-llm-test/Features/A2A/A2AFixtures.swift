//
//  A2AFixtures.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

// MARK: - A2AFixtures

/// Protocol fixtures of the A2A 1.0.0 specification's JSON-RPC binding, shared by the A2A tests.
///
/// The bodies marked as taken from the specification are its own published examples, copied as
/// the specification prints them (`a2a-protocol.org/v1.0.0/specification`, sections 5.4, 6.2, 8.5
/// and 9.4). The others are built in the same shape to exercise what the examples leave out.
/// None was captured from a live A2A server.
nonisolated enum A2AFixtures {
    private static func url(_ string: String) -> URL {
        guard let url = URL(string: string) else { preconditionFailure("A fixture URL is valid") }
        return url
    }

    /// The protected header of the sample card's signature, split only to fit a line.
    private static let signedHeader = "eyJhbGciOiJFUzI1NiIsInR5cCI6IkpPU0UiLCJraWQiOiJrZXktMSIsImprdSI6Imh0dHBz"
        + "Oi8vZXhhbXBsZS5jb20vYWdlbnQvandrcy5qc29uIn0"

    static let endpoint = url("https://georoute-agent.example.com/a2a/v1")
    static let tenant = "tenant-7"
    static let taskID = "task-uuid"
    static let contextID = "context-uuid"

    // MARK: Agent card

    /// The specification's sample card (section 8.5) as it prints it, other than that its long
    /// descriptive strings are shortened and one of its two skills is left out.
    static let specificationCard = """
        {
          "name": "GeoSpatial Route Planner Agent",
          "description": "Provides advanced route planning, traffic analysis, and custom map generation services.",
          "supportedInterfaces": [
            {
              "url": "https://georoute-agent.example.com/a2a/v1",
              "protocolBinding": "JSONRPC",
              "protocolVersion": "1.0"
            },
            {
              "url": "https://georoute-agent.example.com/grpc",
              "protocolBinding": "GRPC",
              "protocolVersion": "1.0"
            },
            {
              "url": "https://georoute-agent.example.com/json",
              "protocolBinding": "HTTP+JSON",
              "protocolVersion": "1.0"
            }
          ],
          "provider": {
            "organization": "Example Geo Services Inc.",
            "url": "https://www.examplegeoservices.com"
          },
          "iconUrl": "https://georoute-agent.example.com/icon.png",
          "version": "1.2.0",
          "documentationUrl": "https://docs.examplegeoservices.com/georoute-agent/api",
          "capabilities": {
            "streaming": true,
            "pushNotifications": true,
            "stateTransitionHistory": false,
            "extendedAgentCard": true
          },
          "securitySchemes": {
            "google": {
              "openIdConnectSecurityScheme": {
                "openIdConnectUrl": "https://accounts.google.com/.well-known/openid-configuration"
              }
            }
          },
          "security": [{ "google": ["openid", "profile", "email"] }],
          "defaultInputModes": ["application/json", "text/plain"],
          "defaultOutputModes": ["application/json", "image/png"],
          "skills": [
            {
              "id": "route-optimizer-traffic",
              "name": "Traffic-Aware Route Optimizer",
              "description": "Calculates the optimal driving route between two or more locations.",
              "tags": ["maps", "routing", "navigation", "directions", "traffic"]
            }
          ],
          "signatures": [
            {
              "protected": "\(signedHeader)",
              "signature": "QFdkNLNszlGj3z3u0YQGt_T9LixY3qtdQpZmsTdDHDe3fXV9y9-B3m2-XgCpzuhiLtE8tV6HXoZKHv4GtHgKQ"
            }
          ]
        }
        """

    /// A card whose only interface is one this client does not implement.
    static let grpcOnlyCard = """
        {
          "name": "Internal Agent",
          "description": "Reachable over gRPC only.",
          "supportedInterfaces": [
            {"url": "https://grpc.example.com/a2a", "protocolBinding": "GRPC", "protocolVersion": "1.0"}
          ],
          "version": "1.0.0",
          "capabilities": {"streaming": true},
          "defaultInputModes": ["text/plain"],
          "defaultOutputModes": ["text/plain"],
          "skills": []
        }
        """

    /// A card in the shape section 4.4.1's field table names, which every optional field left out.
    static let bareCard = """
        {
          "name": "Bare Agent",
          "description": "Answers without streaming.",
          "supportedInterfaces": [
            {
              "url": "https://bare.example.com/a2a",
              "protocolBinding": "jsonrpc",
              "protocolVersion": "1.0",
              "tenant": "acme"
            }
          ],
          "version": "0.1.0",
          "capabilities": {},
          "defaultInputModes": ["text/plain"],
          "defaultOutputModes": ["text/plain"],
          "skills": [],
          "securitySchemes": {
            "key": {"apiKeySecurityScheme": {"description": "A key", "location": "header", "name": "X-Api-Key"}},
            "bearer": {"httpAuthSecurityScheme": {"scheme": "bearer", "bearerFormat": "JWT"}},
            "oauth": {
              "oauth2SecurityScheme": {
                "flows": {"clientCredentials": {"tokenUrl": "https://example.com/token"}},
                "oauth2MetadataUrl": "https://example.com/.well-known/oauth-authorization-server"
              }
            },
            "mtls": {"mtlsSecurityScheme": {"description": "A client certificate"}}
          },
          "securityRequirements": [{"bearer": []}]
        }
        """

    static let cardWithUnknownSecurityScheme = """
        {
          "name": "Agent",
          "description": "A scheme this build does not know.",
          "supportedInterfaces": [],
          "version": "1.0.0",
          "capabilities": {},
          "defaultInputModes": [],
          "defaultOutputModes": [],
          "skills": [],
          "securitySchemes": {"s": {"signedMessageSecurityScheme": {}}}
        }
        """

    // MARK: Envelopes

    /// Where the mock server writes the id of the request an answer answers. A client that
    /// reads the id of another request's answer is caught by it.
    static let idPlaceholder = "@@ID@@"

    /// A successful JSON-RPC answer whose `result` is `result`.
    static func result(_ result: String) -> String {
        #"{"jsonrpc": "2.0", "id": "@@ID@@", "result": \#(result)}"#
    }

    /// The specification's error structure (section 9.5), with its text kept as it prints it so
    /// a test can show none of it leaves the client.
    static func failure(code: Int) -> String {
        """
        {
          "jsonrpc": "2.0",
          "id": "@@ID@@",
          "error": {
            "code": \(code),
            "message": "Task not found: server detail that must stay private",
            "data": [
              {
                "@type": "type.googleapis.com/google.rpc.ErrorInfo",
                "reason": "TASK_NOT_FOUND",
                "domain": "a2a-protocol.org",
                "metadata": {"taskId": "nonexistent-task-id"}
              }
            ]
          }
        }
        """
    }

    /// kagent's refusal of a message for a context that is still busy: the code of an unsupported
    /// operation, with the reason in the metadata of an `ErrorInfo` detail. Written from kagent
    /// v1.0.2's source, not captured.
    /// - parameter isDetailInArray: Whether `error.data` is the list of details the specification
    ///   describes, or the one detail an older server puts there.
    static func sendNotAccepted(retryAfterMs: String, isDetailInArray: Bool = true) -> String {
        let detail = """
        {
          "@type": "type.googleapis.com/google.rpc.ErrorInfo",
          "reason": "UNSUPPORTED_OPERATION",
          "domain": "a2a-protocol.org",
          "metadata": {"reason": "KAGENT_SEND_NOT_ACCEPTED", "retryAfterMs": "\(retryAfterMs)"}
        }
        """
        let data = isDetailInArray ? "[\(detail)]" : detail
        return """
        {
          "jsonrpc": "2.0", "id": "@@ID@@",
          "error": {"code": -32004, "message": "private server detail", "data": \(data)}
        }
        """
    }

    // MARK: Tasks

    /// The specification's stream frames (section 6.2), each as the `result` of a JSON-RPC event.
    static let streamFrames = [
        ##"{"task": {"id": "task-uuid", "contextId": "context-uuid", "status": {"state": "TASK_STATE_WORKING"}}}"##,
        ##"{"artifactUpdate": {"taskId": "task-uuid", "contextId": "context-uuid", "artifact": "##
            + ##"{"artifactId": "artifact-uuid", "name": "Report", "parts": [{"text": "# Climate Change Report\n\n"}]}}}"##,
        ##"{"artifactUpdate": {"taskId": "task-uuid", "contextId": "context-uuid", "artifact": "##
            + ##"{"artifactId": "artifact-uuid", "parts": [{"text": "The planet is warming."}]}, "##
            + ##""append": true, "lastChunk": true}}"##,
        ##"{"statusUpdate": {"taskId": "task-uuid", "contextId": "context-uuid", "status": "##
            + ##"{"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:30:00.000Z"}}}"##
    ]

    /// A task as the specification's JSON carries it, in the state named by its short name, as
    /// the `result` of an answer or of a stream's first event. It carries no artifacts.
    static func taskResult(_ state: String = "completed") -> String {
        let wireState = "TASK_STATE_\(state.uppercased().replacingOccurrences(of: "-", with: "_"))"
        return """
        {"id": "task-uuid", "contextId": "context-uuid",
         "status": {"state": "\(wireState)", "timestamp": "2025-10-28T09:30:00Z"},
         "metadata": {"team": "routing"}}
        """
    }

    /// A task with one artifact holding these parts, in the state named by its short name.
    static func taskResult(_ state: String = "completed", artifactParts parts: String) -> String {
        let artifact = ##"{"artifactId": "artifact-uuid", "name": "Report", "parts": \##(parts)}"##
        return "{\(taskResult(state).dropFirst().dropLast()), \"artifacts\": [\(artifact)]}"
    }

    /// A task with one text artifact, in the state named by its short name.
    static func taskResult(_ state: String = "completed", artifactText text: String) -> String {
        taskResult(state, artifactParts: ##"[{"text": "\##(text)"}]"##)
    }

    /// A task's history: the user's message, and the agent's. It is a comma-separated list with no
    /// surrounding brackets, because every call site splices it into its own history array.
    static let history = ##"{"messageId": "msg-1", "contextId": "context-uuid", "role": "ROLE_USER", "##
        + ##""parts": [{"text": "Plan a route", "mediaType": "text/plain"}]}, {"messageId": "msg-2", "contextId": "context-uuid", "##
        + ##""taskId": "task-uuid", "role": "ROLE_AGENT", "parts": [{"text": "I need a destination."}], "##
        + ##""metadata": {"note": true}}"##

    /// A direct reply as the `result` of an answer: a message and no task.
    static let messageResult = ##"{"message": {"messageId": "msg-uuid", "contextId": "context-uuid", "role": "ROLE_AGENT", "##
        + ##""parts": [{"text": "Hi."}]}}"##

    /// A recorded ListTasks page shape, with the caller supplying the task JSON array.
    static func listTasksResult(tasks: String, nextPageToken: String = "") -> String {
        ##"{\"tasks\": [\#(tasks)], \"nextPageToken\": \"\#(nextPageToken)\"}"##
    }

    /// Every kind of part the specification defines, as an artifact's content.
    static let everyPartJSON = """
        [
          {"text": "Hello", "mediaType": "text/plain", "metadata": {"kind": "prose"}},
          {"url": "https://files.example.com/map.png", "filename": "map.png", "mediaType": "image/png"},
          {"raw": "SGVsbG8=", "filename": "notes.txt", "mediaType": "text/plain"},
          {"raw": "not base64!", "filename": "broken.bin"},
          {"mediaType": "application/json"},
          {"data": {"origin": {"lat": 37.422}}, "mediaType": "application/geo+json"}
        ]
        """

    /// The JSON a text-only user message is sent as.
    static let userMessageJSON =
        ##"{"messageId":"m1","contextId":"c1","role":"ROLE_USER","parts":[{"text":"Hello","mediaType":"text/plain"}]}"##

    static let sendParametersRequestDefault =
        ##"{"message":{"messageId":"m1","contextId":"c1","role":"ROLE_USER","parts":[{"te"##
        + ##"xt":"Hello","mediaType":"text/plain"}]},"configuration":{}}"##

    /// The JSON of a send request that names its tenant and its configuration.
    static let sendParametersWithTenantAndConfiguration =
        ##"{"tenant":"acme","message":{"messageId":"m1","contextId":"c1","taskId":"t1","role":"ROLE_USER","part"##
        + ##"s":[{"text":"Hello","mediaType":"text/plain"}]},"configuration":{"acceptedOutputModes":["text/plain""##
        + ##"],"returnImmediately":true}}"##
    /// The JSON of a `ListTasks` request narrowed by every field it has.
    static let listTasksParameters =
        ##"{"tenant":"acme","contextId":"c1","status":"TASK_STATE_WORKING","pageSize":50,"pageToken":"cursor","##
        + ##""historyLength":0,"statusTimestampAfter":"2025-10-28T10:30:00Z","includeArtifacts":false}"##

    /// The same request with artifacts on: the flag travels as `true`, never omitted, so the
    /// server keeps the artifacts that carry an agent's reply.
    static let listTasksParametersWithArtifacts =
        ##"{"tenant":"acme","contextId":"c1","status":"TASK_STATE_WORKING","pageSize":50,"pageToken":"cursor","##
        + ##""historyLength":0,"statusTimestampAfter":"2025-10-28T10:30:00Z","includeArtifacts":true}"##
}

// MARK: - A2ATestClock

/// The clock and the pause a polled turn uses in tests: every pause advances the clock by the
/// pause it was asked for and is counted, so a test drives a turn without sleeping.
///
/// Safety: `instant` and `pauseCount` are read and written under `lock` only. The repository
/// calls both from its own task and the test reads them from the main actor.
nonisolated final class A2ATestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant: Date
    private var pauses: [Duration] = []

    /// - parameter start: The time the clock begins at.
    init(start: Date = Date(timeIntervalSince1970: 1_761_647_400)) {
        instant = start
    }

    /// Moves the clock forward without a pause, as a slow answer would.
    func advance(by interval: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        instant = instant.addingTimeInterval(interval)
    }

    var now: Date {
        get {
            lock.lock()
            defer { lock.unlock() }
            return instant
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            instant = newValue
        }
    }

    var pauseDurations: [Duration] {
        lock.lock()
        defer { lock.unlock() }
        return pauses
    }

    func pause(for duration: Duration) async throws {
        let seconds = Double(duration.components.seconds)
        try Task.checkCancellation()
        lock.withLock {
            pauses.append(duration)
            instant = instant.addingTimeInterval(seconds)
        }
        try Task.checkCancellation()
    }
}

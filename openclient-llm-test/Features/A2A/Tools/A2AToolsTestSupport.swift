//
//  A2AToolsTestSupport.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// MARK: - A2AToolsFixtures

/// The saved agents and the tool context the A2A tool tests share.
nonisolated enum A2AToolsFixtures {
    static let geoAgent = makeRecord(
        id: "agent-geo", name: "Geo Agent", authentication: .openIDConnect,
        skills: [
            A2AAgentSkillRecord(id: "route", name: "Route planning", description: "Plans routes.", tags: []),
            A2AAgentSkillRecord(id: "traffic-scan", name: "", description: "Scans traffic.", tags: [])
        ]
    )

    static let anonymousAgent = makeRecord(id: "agent-anon", name: "Anonymous Agent", authentication: .none)

    /// The call every invocation test makes, to the agent that needs no sign-in.
    static let call = #"{"agentId": "agent-anon", "message": "Hello"}"#

    static func makeRecord(
        id: String, name: String, authentication: A2AAgentAuthentication, skills: [A2AAgentSkillRecord] = []
    ) -> A2AAgentRecord {
        let host = id.replacingOccurrences(of: "-", with: "")
        return A2AAgentRecord(
            id: id,
            cardURL: "https://\(host).example.com/.well-known/agent-card.json",
            endpointURL: "https://\(host).example.com/rpc",
            tenant: "",
            name: name,
            description: "Plans routes.",
            skills: skills,
            authentication: authentication,
            legacyIDs: []
        )
    }

    /// A context whose agents all answer over `transport`.
    static func makeContext(
        _ transport: MockA2ATransport,
        agents: [A2AAgentRecord] = [anonymousAgent],
        permission: MCPToolPermission = .alwaysAllow,
        isSignedIn: Bool = true,
        streaming: Bool = false,
        askPermission: (@Sendable (String, A2AToolRequest) async throws -> Bool)? = nil,
        answerQuestions: (@Sendable (String, A2AToolInputRequired) async throws -> [KagentQuestionAnswer])? = nil,
        taskLedger: A2AToolTaskLedger = A2AToolTaskLedger(),
        contacted: LockedBox<[String]> = LockedBox([])
    ) -> A2AToolContext {
        A2AToolContext(
            agents: agents,
            permissionFor: { _ in permission },
            isSignedIn: { $0.authentication == .none || isSignedIn },
            repositoryFor: { agentID in
                contacted.withValue { $0.append(agentID) }
                return makeRepository(transport, streaming: streaming)
            },
            askPermission: askPermission,
            answerQuestions: answerQuestions,
            taskLedger: taskLedger
        )
    }

    static func makeRepository(_ transport: MockA2ATransport, streaming: Bool) -> A2AClientRepository {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: A2AFixtures.tenant,
            supportsStreaming: streaming
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        return A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
    }

    static func decode<T: Decodable>(_ result: ToolExecutionResult) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(result.text.utf8))
    }

    /// The answer to a send, with a task in this state.
    static func sent(_ task: String) -> MockA2ATransport.Reply {
        .json(body: A2AFixtures.result(#"{"task": \#(task)}"#))
    }

    /// A task that waits on two questions: one of single choice, and one that takes several.
    static func waitingTask(requestID: String = "req-1") -> String {
        ##"""
        {"id": "task-uuid", "contextId": "context-uuid", "status": {
          "state": "TASK_STATE_INPUT_REQUIRED",
          "message": {
            "messageId": "msg-\##(requestID)", "contextId": "context-uuid", "taskId": "task-uuid", "role": "ROLE_AGENT",
            "parts": [{"text": "Two questions", "mediaType": "text/plain"}],
            "metadata": {"https://kagent.dev/extensions/hitl/v1": {
              "type": "ask_user_request", "id": "\##(requestID)", "questions": [
                {"question": "Which route?", "choices": ["Fastest", "Scenic"], "multiple": false},
                {"question": "Which stops?", "choices": ["Museum", "Park"], "multiple": true}
              ]}},
            "extensions": ["https://kagent.dev/extensions/hitl/v1"]
          }}}
        """##
    }
}

// MARK: - RecordingQuestionResponder

/// A question responder that records every question it is asked and answers with the scripted
/// replies in order, then with the last one.
@MainActor
final class RecordingQuestionResponder: UserQuestionResponding {
    private(set) var asked: [UserQuestion] = []
    private var replies: [Result<UserQuestionReply, any Error>]
    /// Runs while a question is open.
    var whileOpen: () async -> Void = {}

    init(_ replies: Result<UserQuestionReply, any Error>...) {
        self.replies = replies
    }

    func answer(_ question: UserQuestion) async throws -> UserQuestionReply {
        asked.append(question)
        await whileOpen()
        return try (replies.count > 1 ? replies.removeFirst() : replies[0]).get()
    }
}

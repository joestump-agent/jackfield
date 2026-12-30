//
//  A2AToolsTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The four A2A tools over the mock transport: discovery of the saved catalog, a streamed call
/// folded into its result, the `return` wait, status and cancel reads, and the permission,
/// unknown-agent, network, and timeout stops.
@MainActor
/// Safety: `transport` is written by `setUp` on the main actor before any test runs and only read
/// afterwards on the main actor. The unchecked conformance lets the test's own helper take an
/// `async` argument.
final class A2AToolsTests: XCTestCase, @unchecked Sendable {
    private var transport: MockA2ATransport!

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://a2a-tools.test")!)
    }

    // MARK: - Tests — Discovery

    func test_listAgents_savedCatalog_reportsIdNameSkillsSignInAndPermission() async throws {
        // Given
        let context = makeContext(
            agents: [Self.geoAgent, Self.anonymousAgent],
            permissionFor: { agentID in agentID == Self.geoAgent.id ? .alwaysAllow : .ask }
        )

        // When
        let result = try await A2AListAgentsTool(context: context).execute(arguments: "{}")
        let output = try JSONDecoder().decode(A2AAgentsListOutput.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(output.agents.count, 2)
        let geo = try XCTUnwrap(output.agents.first)
        XCTAssertEqual(geo.id, Self.geoAgent.id)
        XCTAssertEqual(geo.name, "Geo Agent")
        XCTAssertEqual(geo.skills, ["Route planning", "traffic-scan"])
        XCTAssertTrue(geo.signInRequired)
        XCTAssertEqual(geo.permission, .alwaysAllow)
        let anonymous = try XCTUnwrap(output.agents.last)
        XCTAssertFalse(anonymous.signInRequired)
        XCTAssertEqual(anonymous.permission, .ask)
    }

    func test_listAgents_noSavedAgents_isNotAdvertised() async throws {
        // Given
        let context = makeContext(agents: [])

        // Then
        XCTAssertFalse(A2AListAgentsTool(context: context).isAvailableForAdvertisement)
    }

    // MARK: - Tests — Invocation

    func test_callAgent_streamingCompletedTurn_answersTheFoldedResult() async throws {
        // Given
        let context = makeContext(agents: [Self.geoAgent])
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .stream(events: frames))

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-geo", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.taskId, A2AFixtures.taskID)
        XCTAssertEqual(payload.contextId, A2AFixtures.contextID)
        XCTAssertEqual(payload.state, .completed)
        XCTAssertEqual(payload.finalResponse, "# Climate Change Report\n\nThe planet is warming.")
        XCTAssertEqual(payload.artifacts.count, 1)
        XCTAssertFalse(payload.openInAgentChat)
        XCTAssertNil(payload.error)
    }

    func test_callAgent_waitReturn_answersAsSoonAsTheAgentHasTheTask() async throws {
        // Given
        let context = makeContext(agents: [Self.anonymousAgent], streaming: false)
        let running = A2AFixtures.taskResult("working", artifactText: "Working")
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(#"{"task": \#(running)}"#)))

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-anon", "message": "Hello", "wait": "return"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.taskId, A2AFixtures.taskID)
        XCTAssertEqual(payload.state, .working)
        XCTAssertTrue(payload.openInAgentChat)
    }

    func test_callAgent_denyPermission_stopsWithPermissionDeniedAndNoNetworkCall() async throws {
        // Given
        let context = makeContext(agents: [Self.geoAgent], permissionFor: { _ in .deny })

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-geo", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.error?.code, "permissionDenied")
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func test_callAgent_askPermissionProceedsWhenNoResponderIsWired() async throws {
        // Given
        let context = makeContext(agents: [Self.anonymousAgent], streaming: false)
        let working = A2AFixtures.taskResult("working")
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(#"{"task": \#(working)}"#)))
        let settled = A2AFixtures.taskResult("completed")
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(settled)))

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-anon", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.state, .completed)
        XCTAssertNil(payload.error)
        XCTAssertFalse(transport.requests(for: "SendMessage").isEmpty)
    }

    func test_callAgent_askPermissionRefusedByTheUser_stopsWithPermissionDenied() async throws {
        // Given
        let context = makeContext(
            agents: [Self.anonymousAgent], streaming: false, askPermission: { _ in false }
        )

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-anon", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.error?.code, "permissionDenied")
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func test_callAgent_askPermission_answeredAllow_proceedsAndMakesTheNetworkCall() async throws {
        // Given
        let responder = RecordingQuestionResponder(reply: .answered("Allow"))
        let context = makeContext(
            agents: [Self.anonymousAgent], streaming: false, askPermission: Self.sheetAsk(responder)
        )
        let working = A2AFixtures.taskResult("working")
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(#"{"task": \#(working)}"#)))
        let settled = A2AFixtures.taskResult("completed")
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(settled)))

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-anon", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.state, .completed)
        XCTAssertNil(payload.error)
        XCTAssertFalse(transport.requests(for: "SendMessage").isEmpty)
        let asked = try XCTUnwrap(responder.asked.last)
        XCTAssertEqual(asked.toolName, "call_a2a_agent")
        XCTAssertEqual(asked.prompt, "Allow Anonymous Agent to run?")
        XCTAssertEqual(asked.choices, ["Allow", "Deny"])
        XCTAssertFalse(asked.allowsFreeText)
    }

    func test_callAgent_askPermission_declinedByTheSheet_stopsWithPermissionDeniedAndNoNetworkCall() async throws {
        // Given
        let responder = RecordingQuestionResponder(reply: .declined)
        let context = makeContext(
            agents: [Self.anonymousAgent], streaming: false, askPermission: Self.sheetAsk(responder)
        )

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-anon", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.error?.code, "permissionDenied")
        XCTAssertEqual(responder.asked.count, 1)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func test_callAgent_askPermission_thrownQuestion_stopsWithPermissionDenied() async throws {
        // Given
        let responder = RecordingQuestionResponder(reply: .answered("Allow"))
        responder.error = CancellationError()
        let context = makeContext(
            agents: [Self.anonymousAgent], streaming: false, askPermission: Self.sheetAsk(responder)
        )

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-anon", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.error?.code, "permissionDenied")
        XCTAssertEqual(responder.asked.count, 1)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func test_callAgent_inputRequiredResult_presentsTheAgentsQuestionsToTheUser() async throws {
        // Given
        let presented = PresentedInputRequiredBox()
        let context = makeContext(
            agents: [Self.anonymousAgent], streaming: false,
            presentInputRequired: { inputRequired in presented.record(inputRequired) }
        )
        let task = ##"""
        {
         "id": "task-uuid",
         "contextId": "context-uuid",
         "status": {
          "state": "TASK_STATE_INPUT_REQUIRED",
          "timestamp": "2025-10-28T10:30:00.000Z",
          "message": {
           "messageId": "msg-q",
           "contextId": "context-uuid",
           "taskId": "task-uuid",
           "role": "ROLE_AGENT",
           "parts": [
            {
             "text": "Two questions",
             "mediaType": "text/plain"
            }
           ],
           "metadata": {
            "https://kagent.dev/extensions/hitl/v1": {
             "type": "ask_user_request",
             "id": "req-1",
             "questions": [
              {
               "question": "Which route?",
               "choices": [
                "Fastest",
                "Scenic"
               ],
               "multiple": false
              },
              {
               "question": "Which stops?",
               "choices": [],
               "multiple": true
              }
             ]
            }
           },
           "extensions": [
            "https://kagent.dev/extensions/hitl/v1"
           ]
          }
         },
         "artifacts": [],
         "history": [],
         "metadata": {
          "team": "routing"
         }
        }
        """##
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(#"{"task": \#(task)}"#)))

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-anon", "message": "Hello", "wait": "return"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.inputRequired?.requestId, "req-1")
        let shown = try XCTUnwrap(presented.all.last)
        XCTAssertEqual(shown.requestId, "req-1")
        XCTAssertEqual(shown.questions.count, 2)
        XCTAssertEqual(shown.questions.first?.prompt, "Which route?")
        XCTAssertEqual(shown.questions.first?.choices, ["Fastest", "Scenic"])
        XCTAssertFalse(try XCTUnwrap(shown.questions.first).allowsMultiple)
        XCTAssertEqual(shown.questions.last?.prompt, "Which stops?")
        XCTAssertEqual(shown.questions.last?.choices, [])
        XCTAssertTrue(try XCTUnwrap(shown.questions.last).allowsMultiple)
    }

    func test_callAgent_unknownAgent_stopsWithAgentNotFound() async throws {
        // Given
        let context = makeContext(agents: [Self.geoAgent])

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "no-such-agent", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.error?.code, "agentNotFound")
    }

    func test_callAgent_networkFailure_reportsTheNetworkError() async throws {
        // Given
        let context = makeContext(agents: [Self.anonymousAgent], streaming: false)
        transport.respond(to: "SendMessage", with: .failure(URLError(.notConnectedToInternet)))

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-anon", "message": "Hello"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.state, .failed)
        XCTAssertEqual(payload.error?.code, "network")
    }

    func test_callAgent_waitRunsPastTheTimeout_reportsTheTimeoutAndKeepsTheTask() async throws {
        // Given
        let context = makeContext(agents: [Self.geoAgent])
        transport.respond(to: "SendStreamingMessage", with: .stall)

        // When
        let result = try await A2ACallAgentTool(context: context)
            .execute(arguments: #"{"agentId": "agent-geo", "message": "Hello", "timeoutSeconds": 1}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.state, .failed)
        XCTAssertEqual(payload.error?.code, "timeout")
    }

    // MARK: - Tests — Status and cancel

    func test_taskStatus_answersTheTaskAsItStands() async throws {
        // Given
        let context = makeContext(agents: [Self.geoAgent], streaming: false)
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("working"))))

        // When
        let result = try await A2ATaskStatusTool(context: context).execute(arguments: #"{"taskId": "task-uuid"}"#)
        let payload = try JSONDecoder().decode(A2AToolResult.self, from: Data(result.text.utf8))

        // Then
        XCTAssertEqual(payload.taskId, A2AFixtures.taskID)
        XCTAssertEqual(payload.contextId, A2AFixtures.contextID)
        XCTAssertEqual(payload.state, .working)
        XCTAssertTrue(payload.openInAgentChat)
        XCTAssertNil(payload.error)
    }

    func test_cancelTask_runningTask_reportsCancelledWithTheStateItLeft() async throws {
        // Given
        let context = makeContext(agents: [Self.geoAgent], streaming: false)
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("canceled"))))

        // When
        let result = try await A2ACancelTaskTool(context: context).execute(arguments: #"{"taskId": "task-uuid"}"#)
        let output = try JSONDecoder().decode(A2ACancelTaskOutput.self, from: Data(result.text.utf8))

        // Then
        XCTAssertTrue(output.cancelled)
        XCTAssertEqual(output.state, .cancelled)
    }

    func test_cancelTask_taskThatAlreadyFinished_reportsNotCancelledWithItsState() async throws {
        // Given
        let context = makeContext(agents: [Self.geoAgent], streaming: false)
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed"))))

        // When
        let result = try await A2ACancelTaskTool(context: context).execute(arguments: #"{"taskId": "task-uuid"}"#)
        let output = try JSONDecoder().decode(A2ACancelTaskOutput.self, from: Data(result.text.utf8))

        // Then
        XCTAssertFalse(output.cancelled)
        XCTAssertEqual(output.state, .completed)
    }

    // MARK: - Tests — Registry registration

    func test_registry_savedAgents_advertisesTheFourTools() {
        // Given
        let registry = ToolRegistry(tools: [], a2a: makeContext(agents: [Self.geoAgent]))

        // When
        let names = Set(registry.definitions.map(\.function.name))

        // Then
        XCTAssertEqual(names, ["list_a2a_agents", "call_a2a_agent", "a2a_task_status", "a2a_cancel_task"])
    }

    func test_registry_noSavedAgents_keepsTheA2AToolsOutOfTheRequest() {
        // Given
        let registry = ToolRegistry(tools: [], a2a: makeContext(agents: []))

        // Then
        XCTAssertFalse(registry.definitions.contains { $0.function.name == "list_a2a_agents" })
    }

    // MARK: - Private

    nonisolated static let geoAgent = makeRecord(
        id: "agent-geo", name: "Geo Agent", authentication: .openIDConnect,
        skills: [
            A2AAgentSkillRecord(id: "route", name: "Route planning", description: "Plans routes.", tags: []),
            A2AAgentSkillRecord(id: "traffic-scan", name: "", description: "Scans traffic.", tags: [])
        ]
    )

    nonisolated static let anonymousAgent = makeRecord(
        id: "agent-anon", name: "Anonymous Agent", authentication: .none, description: ""
    )

    nonisolated static func makeRecord(
        id: String,
        name: String,
        authentication: A2AAgentAuthentication,
        description: String = "Plans routes.",
        skills: [A2AAgentSkillRecord] = [],
        legacyIDs: [String] = []
    ) -> A2AAgentRecord {
        A2AAgentRecord(
            id: id,
            cardURL: "https://\(id.replacingOccurrences(of: "-", with: "")).example.com/.well-known/agent-card.json",
            endpointURL: "https://\(id.replacingOccurrences(of: "-", with: "")).example.com/rpc",
            tenant: "",
            name: name,
            description: description,
            skills: skills,
            authentication: authentication,
            legacyIDs: legacyIDs
        )
    }

    func makeContext(
        agents: [A2AAgentRecord],
        permissionFor: @escaping @Sendable (String) async -> MCPToolPermission = { _ in .ask },
        isSignedIn: @escaping @Sendable (A2AAgentRecord) async -> Bool = { _ in true },
        streaming: Bool = true,
        askPermission: (@Sendable (String) async throws -> Bool)? = nil,
        presentInputRequired: (@Sendable (A2AToolInputRequired) async -> Void)? = nil
    ) -> A2AToolContext {
        guard let transport = self.transport else {
            preconditionFailure("setUp assigns the transport before any test runs")
        }
        return A2AToolContext(
            agents: agents,
            permissionFor: permissionFor,
            isSignedIn: isSignedIn,
            repositoryFor: { agentID in
                guard agents.record(named: agentID) != nil else {
                    throw A2AToolError.agentNotFound
                }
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
            },
            askPermission: askPermission,
            presentInputRequired: presentInputRequired
        )
    }

    /// Builds the `askPermission` closure production wires: it puts the permission question to a
    /// question responder, exactly as the chat view model does through its coordinator.
    nonisolated static func sheetAsk(
        _ responder: RecordingQuestionResponder
    ) -> @Sendable (String) async throws -> Bool {
        { agentName in
            let question = UserQuestion(
                id: UUID(),
                toolCallId: UUID().uuidString,
                toolName: "call_a2a_agent",
                content: UserQuestionContent(
                    prompt: "Allow \(agentName) to run?",
                    choices: ["Allow", "Deny"],
                    allowsFreeText: false
                )
            )
            do {
                let reply = try await responder.answer(question)
                if case .answered(let answer) = reply {
                    return answer == "Allow"
                }
                return false
            } catch {
                return false
            }
        }
    }
}

// MARK: - RecordingQuestionResponder

/// A question responder that records every question it is asked and answers with a chosen reply,
/// or throws a chosen error, so a test can drive both halves of the permission seam.
///
/// Safety: `asked` is read and written under `lock` only. The `@unchecked` conformance lets the
/// responder cross the `@Sendable` closure boundary that `askPermission` lives behind.
nonisolated final class RecordingQuestionResponder: UserQuestionResponding, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UserQuestion] = []

    /// The reply every question gets, unless an error is set.
    let reply: UserQuestionReply
    /// When set, every question throws this error instead of answering.
    var error: (any Error)?

    init(reply: UserQuestionReply, error: (any Error)? = nil) {
        self.reply = reply
        self.error = error
    }

    var asked: [UserQuestion] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func answer(_ question: UserQuestion) async throws -> UserQuestionReply {
        lock.withLock {
            storage.append(question)
        }
        if let error {
            throw error
        }
        return reply
    }
}

// MARK: - PresentedInputRequiredBox

/// Records the input-required payloads the presentation closure received.
///
/// Safety: `entries` is read and written under `lock` only. The `@unchecked` conformance lets the
/// box cross the `@Sendable` closure boundary that `presentInputRequired` lives behind.
nonisolated final class PresentedInputRequiredBox: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [A2AToolInputRequired] = []

    func record(_ inputRequired: A2AToolInputRequired) {
        lock.lock()
        entries.append(inputRequired)
        lock.unlock()
    }

    var all: [A2AToolInputRequired] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

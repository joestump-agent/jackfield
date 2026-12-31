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

/// The A2A tools over the mock transport: discovery of the saved catalog, calls and their results,
/// and the checks that stop a call before the network. `A2AToolsTaskTests` covers status and cancel.
@MainActor
final class A2AToolsTests: XCTestCase {
    private typealias Fixtures = A2AToolsFixtures

    private var transport: MockA2ATransport!

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://a2a-tools.test")!)
    }

    // MARK: - Tests — Discovery

    func test_listAgents_savedCatalog_reportsIdNameSkillsSignInAndPermission() async throws {
        // Given
        let context = Fixtures.makeContext(
            transport, agents: [Fixtures.geoAgent, Fixtures.anonymousAgent], permission: .deny
        )

        // When
        let output: A2AAgentsListOutput = try Fixtures.decode(
            await A2AListAgentsTool(context: context).execute(arguments: "{}")
        )

        // Then
        XCTAssertEqual(output.agents.map(\.id), ["agent-geo", "agent-anon"])
        let geo = try XCTUnwrap(output.agents.first)
        XCTAssertEqual(geo.name, "Geo Agent")
        XCTAssertEqual(geo.skills, ["Route planning", "traffic-scan"])
        XCTAssertEqual(output.agents.map(\.signInRequired), [true, false])
        XCTAssertEqual(geo.permission, .deny)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Tests — Invocation

    func test_callAgent_streamingCompletedTurn_answersTheFoldedResult() async throws {
        // Given
        let context = Fixtures.makeContext(transport, streaming: true)
        transport.respond(
            to: "SendStreamingMessage", with: .stream(events: A2AFixtures.streamFrames.map(A2AFixtures.result))
        )

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.taskId, A2AFixtures.taskID)
        XCTAssertEqual(payload.contextId, A2AFixtures.contextID)
        XCTAssertEqual(payload.state, .completed)
        XCTAssertEqual(payload.finalResponse, "# Climate Change Report\n\nThe planet is warming.")
        XCTAssertEqual(payload.artifacts.count, 1)
        XCTAssertNil(payload.error)
    }

    func test_callAgent_contextAndTask_areSentWithTheMessage() async throws {
        // Given
        let context = Fixtures.makeContext(transport)
        transport.respond(to: "SendMessage", with: Fixtures.sent(A2AFixtures.taskResult("completed")))

        // When
        _ = try await call(
            context, #"{"agentId": "agent-anon", "message": "Hello", "contextId": "ctx-9", "taskId": "task-9"}"#
        )

        // Then
        let sent = transport.requests(for: "SendMessage").first?.envelope?.parameter("message")
        guard case .object(let message)? = sent else { return XCTFail("Expected a message") }
        XCTAssertEqual(message["contextId"]?.string, "ctx-9")
        XCTAssertEqual(message["taskId"]?.string, "task-9")
    }

    func test_callAgent_networkFailure_reportsTheNetworkError() async throws {
        // Given
        let context = Fixtures.makeContext(transport)
        transport.respond(to: "SendMessage", with: .failure(URLError(.notConnectedToInternet)))

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.state, .failed)
        XCTAssertEqual(payload.error?.code, "network")
    }

    func test_callAgent_brokenOrTimedOutFirstTurn_namesTheTaskItWasSentTo() async throws {
        let replies: [(MockA2ATransport.Reply, A2AToolTaskState)] = [
            (.failure(URLError(.notConnectedToInternet)), .failed), (.stall, .working)
        ]
        let arguments = #"{"agentId": "agent-anon", "message": "Hello", "contextId": "ctx-9", "taskId": "task-9","#
            + #" "timeoutSeconds": 1}"#
        for (reply, state) in replies {
            let code = state == .failed ? "network" : "timeout"
            // Given
            transport.respond(to: "SendMessage", with: reply)
            let ledger = A2AToolTaskLedger()

            // When
            let payload = try await call(Fixtures.makeContext(transport, taskLedger: ledger), arguments)

            // Then
            XCTAssertEqual(payload.error?.code, code)
            XCTAssertEqual(payload.taskId, "task-9", code)
            XCTAssertEqual(payload.contextId, "ctx-9", code)
            XCTAssertEqual(payload.state, state, code)
            // The ids were the model's: the agent never said that it runs this task.
            XCTAssertNil(ledger.entry(for: A2ATaskInput(taskId: "task-9", contextId: "ctx-9")))
        }
    }

    // MARK: - Tests — Stops before the network

    func test_callAgent_refusedBeforeTheNetwork_contactsNoAgent() async throws {
        let signedOut = Fixtures.makeRecord(id: "agent-anon", name: "Signed Out", authentication: .bearerToken)
        let refusals: [(A2AToolContext, String)] = [
            (Fixtures.makeContext(transport, permission: .deny), "permissionDenied"),
            // Nothing can put the question to the user, so an unanswered permission is none.
            (Fixtures.makeContext(transport, permission: .ask), "permissionDenied"),
            (
                Fixtures.makeContext(transport, permission: .ask, askPermission: { _, _ in false }),
                "permissionDenied"
            ),
            (Fixtures.makeContext(transport, agents: [signedOut], isSignedIn: false), "notSignedIn"),
            (Fixtures.makeContext(transport, agents: [Fixtures.geoAgent]), "agentNotFound")
        ]
        for (context, code) in refusals {
            // When
            let payload = try await call(context)

            // Then
            XCTAssertEqual(payload.error?.code, code)
            XCTAssertTrue(transport.requests.isEmpty, code)
        }
    }

    // MARK: - Tests — Registration

    func test_registry_advertisesTheFourToolsOnlyWithSavedAgents() {
        // Given
        let registry = ToolRegistry(tools: [], a2a: Fixtures.makeContext(transport))
        let empty = ToolRegistry(tools: [], a2a: Fixtures.makeContext(transport, agents: []))

        // Then
        XCTAssertEqual(
            Set(registry.definitions.map(\.function.name)),
            ["list_a2a_agents", "call_a2a_agent", "a2a_task_status", "a2a_cancel_task"]
        )
        XCTAssertTrue(empty.definitions.isEmpty)
    }

    func test_chatContext_savedAgents_comesFromTheChatsSettings() async throws {
        // Given
        let settings = MockSettingsManager()
        let viewModel = ChatViewModel(settingsManager: settings)
        XCTAssertNil(viewModel.makeA2AToolContext(messages: nil))

        // When
        settings.a2aAgents = [Fixtures.anonymousAgent]
        settings.setMCPToolPermission(.deny, for: "a2a.agent-anon")

        // Then
        let context = try XCTUnwrap(viewModel.makeA2AToolContext(messages: nil))
        XCTAssertEqual(context.agents.map(\.id), ["agent-anon"])
        XCTAssertNotNil(context.askPermission)
        XCTAssertNotNil(context.answerQuestions)
        let payload = try await call(context)
        XCTAssertEqual(payload.error?.code, "permissionDenied")
    }

    // MARK: - Private

    private func call(_ context: A2AToolContext, _ arguments: String = Fixtures.call) async throws -> A2AToolResult {
        try Fixtures.decode(await A2ACallAgentTool(context: context).execute(arguments: arguments))
    }
}

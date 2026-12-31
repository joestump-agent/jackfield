//
//  A2AToolsQuestionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// What the A2A tools ask the user: the permission for a call, and the questions of an agent whose
/// task the answers then continue.
@MainActor
final class A2AToolsQuestionTests: XCTestCase {
    private typealias Fixtures = A2AToolsFixtures

    private var transport: MockA2ATransport!

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://a2a-tools.test")!)
    }

    // MARK: - Tests — Permission

    func test_askPermission_onlyAllowLetsTheCallThrough() async throws {
        let replies: [(UserQuestionReply, Bool)] = [
            (.answered(String(localized: "Allow")), true), (.answered(String(localized: "Deny")), false),
            (.declined, false)
        ]
        for (reply, isAllowed) in replies {
            // Given
            let responder = RecordingQuestionResponder(.success(reply))

            // When
            let answer = try await A2AToolQuestionAsker(responder: responder)
                .askPermission(agentName: "Geo\nAgent", request: Self.request("Hi"))

            // Then
            XCTAssertEqual(answer, isAllowed)
            let question = try XCTUnwrap(responder.asked.first)
            XCTAssertEqual(question.toolName, "call_a2a_agent")
            XCTAssertTrue(question.prompt.hasPrefix(String(localized: "Allow \("Geo Agent") to run?") + "\n"))
            XCTAssertEqual(question.choices.count, 2)
            XCTAssertFalse(question.allowsFreeText)
        }
    }

    func test_askPermission_abandonedQuestion_isACancelledCallAndNotADenial() async throws {
        // Given
        let asker = A2AToolQuestionAsker(responder: RecordingQuestionResponder(.failure(CancellationError())))
        let context = Fixtures.makeContext(
            transport, permission: .ask, askPermission: { try await asker.askPermission(agentName: $0, request: $1) }
        )

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.error?.code, "cancelled")
        XCTAssertEqual(payload.state, .cancelled)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func test_askPermission_call_showsTheWholeMessageAndWhatIsHiddenInIt() async throws {
        // When
        let prompt = try await permissionPrompt(.call(A2ACallAgentInput(
            agentId: "agent-anon", message: "Line one\nMy PIN\u{202E}\u{E0041} is 1234",
            contextId: "ctx\n9", taskId: "task-9"
        )))

        // Then
        XCTAssertTrue(prompt.contains("\nLine one\nMy PIN\\u{202E}\\u{E0041} is 1234\n"), prompt)
        XCTAssertTrue(prompt.contains("task-9"))
        XCTAssertTrue(prompt.contains("ctx 9"))
        XCTAssertFalse(prompt.contains("…"))
    }

    func test_askPermission_longMessage_saysFirstThatItWasShortened() async throws {
        // Given
        let limit = A2AToolQuestionAsker.maximumMessageLength
        let whole = String(repeating: "a", count: limit)

        // When
        let complete = try await permissionPrompt(Self.request(whole))
        let shortened = try await permissionPrompt(Self.request(whole + "bcd"))

        // Then
        XCTAssertTrue(complete.hasSuffix("\n" + whole))
        XCTAssertTrue(shortened.hasSuffix("\n" + whole + "…"))
        let title = try XCTUnwrap(shortened.components(separatedBy: "\n").dropLast().last)
        XCTAssertTrue(title.contains((limit + 3).formatted()), title)
        XCTAssertNotEqual(title, complete.components(separatedBy: "\n").dropLast().last)
    }

    func test_askPermission_taskRequests_nameTheActionAndTheTask() async throws {
        // When
        let read = try await permissionPrompt(.readTask(id: "task-9"))
        let cancel = try await permissionPrompt(.cancelTask(id: "task-9"))

        // Then
        XCTAssertTrue(read.hasPrefix(String(localized: "Allow reading a task from \("Geo Agent")?")), read)
        XCTAssertTrue(cancel.hasPrefix(String(localized: "Allow cancelling a task of \("Geo Agent")?")), cancel)
        for prompt in [read, cancel] { XCTAssertTrue(prompt.contains("task-9")) }
    }

    func test_callAgent_askPermission_showsTheMessageThatIsSent() async throws {
        // Given
        let responder = RecordingQuestionResponder(.success(.declined))
        let asker = A2AToolQuestionAsker(responder: responder)
        let context = Fixtures.makeContext(
            transport, permission: .ask,
            askPermission: { try await asker.askPermission(agentName: $0, request: $1) }
        )

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.error?.code, "permissionDenied")
        XCTAssertTrue(try XCTUnwrap(responder.asked.first).displayPrompt.hasSuffix("\nHello"))
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Tests — Agent questions

    func test_callAgent_inputRequired_continuesTheTaskWithTheUsersAnswers() async throws {
        // Given
        let responder = RecordingQuestionResponder(
            .success(.answered("Scenic")), .success(.answered("Museum\nPark"))
        )
        let context = makeContext(asking: responder)
        transport.respond(to: "SendMessage", with: Fixtures.sent(Fixtures.waitingTask()))
        transport.respond(
            to: "SendMessage", with: Fixtures.sent(A2AFixtures.taskResult("completed", artifactText: "Booked"))
        )

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.state, .completed)
        XCTAssertEqual(payload.finalResponse, "Booked")
        XCTAssertNil(payload.inputRequired)
        XCTAssertEqual(responder.asked.map(\.choices), [["Fastest", "Scenic"], ["Museum", "Park"]])
        XCTAssertEqual(responder.asked.map(\.allowsMultipleChoices), [false, true])
        XCTAssertTrue(try XCTUnwrap(responder.asked.first).prompt.hasSuffix("\nWhich route?"))
        let answer = try XCTUnwrap(transport.requests(for: "SendMessage").last?.envelope?.parameter("message"))
        guard case .object(let message) = answer, case .object(let metadata)? = message["metadata"] else {
            return XCTFail("Expected a message with metadata")
        }
        XCTAssertEqual(message["taskId"]?.string, A2AFixtures.taskID)
        XCTAssertEqual(message["contextId"]?.string, A2AFixtures.contextID)
        XCTAssertEqual(
            metadata,
            KagentTurnEventMapper.answerMetadata(requestID: "req-1", answers: [["Scenic"], ["Museum", "Park"]])
        )
        XCTAssertEqual(message["extensions"], .array([.string(KagentTurnEventMapper.humanInputExtensionURI)]))
    }

    func test_callAgent_agentAsksTheSameRequestAgain_reportsItInsteadOfLooping() async throws {
        // Given
        let responder = RecordingQuestionResponder(.success(.declined))
        let context = makeContext(asking: responder)
        for _ in 0..<3 { transport.respond(to: "SendMessage", with: Fixtures.sent(Fixtures.waitingTask())) }

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.inputRequired?.requestId, "req-1")
        XCTAssertEqual(responder.asked.count, 2)
        XCTAssertEqual(transport.requests(for: "SendMessage").count, 2)
    }

    func test_callAgent_abandonedAgentQuestion_isCancelledAndKeepsTheTask() async throws {
        // Given
        let context = makeContext(asking: RecordingQuestionResponder(.failure(CancellationError())))
        transport.respond(to: "SendMessage", with: Fixtures.sent(Fixtures.waitingTask()))

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.error?.code, "cancelled")
        XCTAssertEqual(payload.taskId, A2AFixtures.taskID)
        XCTAssertEqual(payload.contextId, A2AFixtures.contextID)
        XCTAssertEqual(transport.requests(for: "SendMessage").count, 1)
    }

    func test_callAgent_answeredTurnStallsOrBreaks_keepsTheTaskAndItsContext() async throws {
        let replies: [(MockA2ATransport.Reply, A2AToolTaskState)] = [
            (.stall, .inputRequired), (.failure(URLError(.notConnectedToInternet)), .failed)
        ]
        let arguments = #"{"agentId": "agent-anon", "message": "Hello", "timeoutSeconds": 1}"#
        for (reply, state) in replies {
            let code = state == .failed ? "network" : "timeout"
            // Given
            let context = makeContext(asking: RecordingQuestionResponder(.success(.answered("Scenic"))))
            transport.respond(to: "SendMessage", with: Fixtures.sent(Fixtures.waitingTask()))
            transport.respond(to: "SendMessage", with: reply)

            // When
            let payload = try await call(context, arguments)

            // Then
            XCTAssertEqual(payload.error?.code, code)
            XCTAssertEqual(payload.taskId, A2AFixtures.taskID, code)
            XCTAssertEqual(payload.contextId, A2AFixtures.contextID, code)
            XCTAssertEqual(payload.state, state, code)
            XCTAssertNil(payload.inputRequired, code)
        }
    }

    func test_callAgent_turnsOfStatusUpdatesOnly_everyAnswerNamesTheTaskAndContext() async throws {
        // Given
        let context = makeContext(asking: RecordingQuestionResponder(.success(.declined)), streaming: true)
        for frame in [Self.waitingUpdate("req-1"), Self.waitingUpdate("req-2"), A2AFixtures.streamFrames[3]] {
            transport.respond(to: "SendStreamingMessage", with: .stream(events: [A2AFixtures.result(frame)]))
        }

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.state, .completed)
        XCTAssertEqual(payload.taskId, A2AFixtures.taskID)
        let sent = transport.requests(for: "SendStreamingMessage")
        XCTAssertEqual(sent.count, 3)
        for request in sent.dropFirst() {
            guard case .object(let message)? = request.envelope?.parameter("message") else {
                return XCTFail("Expected a message")
            }
            XCTAssertEqual(message["taskId"]?.string, A2AFixtures.taskID)
            XCTAssertEqual(message["contextId"]?.string, A2AFixtures.contextID)
        }
    }

    // MARK: - Tests — The sheet

    func test_asker_callsSideBySide_askOneQuestionAtATime() async throws {
        // Given: the chat's own coordinator, where a second question cancels the first.
        let coordinator = UserQuestionCoordinator()
        let asker = A2AToolQuestionAsker(responder: coordinator)
        async let first = asker.askPermission(agentName: "One", request: Self.request("Hi"))
        async let second = asker.askPermission(agentName: "Two", request: Self.request("Hi"))

        // When
        for _ in 0..<2 {
            for _ in 0..<1_000 where coordinator.pendingQuestion == nil { await Task.yield() }
            let question = try XCTUnwrap(coordinator.pendingQuestion)
            coordinator.submit(text: String(localized: "Allow"), questionId: question.id)
        }

        // Then
        let answers = try await [first, second]
        XCTAssertEqual(answers, [true, true])
    }

    func test_asker_pausesTheAgentLoopsTimeBudgetWhileTheUserIsAsked() async throws {
        // Given
        let controller = AgentTimeoutController(timeout: .milliseconds(200))
        let hasExpired = LockedBox(false)
        await controller.start { hasExpired.withValue { $0 = true } }
        let responder = RecordingQuestionResponder(.success(.declined))
        responder.whileOpen = { try? await Task.sleep(for: .milliseconds(500)) }

        // When
        _ = try await AgentTimeoutController.$current.withValue(controller) {
            try await A2AToolQuestionAsker(responder: responder)
                .askPermission(agentName: "Geo Agent", request: Self.request("Hi"))
        }

        // Then
        XCTAssertFalse(hasExpired.withValue { $0 })
        await controller.cancel()
    }

    // MARK: - Private

    private static func request(_ message: String) -> A2AToolRequest {
        .call(A2ACallAgentInput(agentId: "agent-anon", message: message))
    }

    /// A status update that waits on a question. Only the update names the task and context.
    private static func waitingUpdate(_ requestID: String) -> String {
        ##"""
        {"statusUpdate": {"taskId": "task-uuid", "contextId": "context-uuid", "status": {
          "state": "TASK_STATE_INPUT_REQUIRED",
          "message": {
            "messageId": "msg-\##(requestID)", "role": "ROLE_AGENT", "parts": [{"text": "Which route?"}],
            "metadata": {"https://kagent.dev/extensions/hitl/v1": {
              "type": "ask_user_request", "id": "\##(requestID)", "questions": [{"question": "Which route?"}]}},
            "extensions": ["https://kagent.dev/extensions/hitl/v1"]
          }}}}
        """##
    }

    /// The question the user sees for a request to the geo agent.
    private func permissionPrompt(_ request: A2AToolRequest) async throws -> String {
        let responder = RecordingQuestionResponder(.success(.declined))
        _ = try await A2AToolQuestionAsker(responder: responder)
            .askPermission(agentName: "Geo Agent", request: request)
        return try XCTUnwrap(responder.asked.first).displayPrompt
    }

    private func makeContext(
        asking responder: RecordingQuestionResponder, streaming: Bool = false
    ) -> A2AToolContext {
        let asker = A2AToolQuestionAsker(responder: responder)
        return Fixtures.makeContext(
            transport, streaming: streaming, answerQuestions: { try await asker.answers(to: $1, agentName: $0) }
        )
    }

    private func call(_ context: A2AToolContext, _ arguments: String = Fixtures.call) async throws -> A2AToolResult {
        try Fixtures.decode(await A2ACallAgentTool(context: context).execute(arguments: arguments))
    }
}

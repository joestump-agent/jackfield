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
                .askPermission(agentName: "Geo\nAgent")

            // Then
            XCTAssertEqual(answer, isAllowed)
            let question = try XCTUnwrap(responder.asked.first)
            XCTAssertEqual(question.toolName, "call_a2a_agent")
            XCTAssertEqual(question.prompt, String(localized: "Allow \("Geo Agent") to run?"))
            XCTAssertEqual(question.choices.count, 2)
            XCTAssertFalse(question.allowsFreeText)
        }
    }

    func test_askPermission_abandonedQuestion_isACancelledCallAndNotADenial() async throws {
        // Given
        let asker = A2AToolQuestionAsker(responder: RecordingQuestionResponder(.failure(CancellationError())))
        let context = Fixtures.makeContext(
            transport, permission: .ask, askPermission: { try await asker.askPermission(agentName: $0) }
        )

        // When
        let payload = try await call(context)

        // Then
        XCTAssertEqual(payload.error?.code, "cancelled")
        XCTAssertEqual(payload.state, .cancelled)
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

    // MARK: - Tests — The sheet

    func test_asker_callsSideBySide_askOneQuestionAtATime() async throws {
        // Given: the chat's own coordinator, where a second question cancels the first.
        let coordinator = UserQuestionCoordinator()
        let asker = A2AToolQuestionAsker(responder: coordinator)
        async let first = asker.askPermission(agentName: "One")
        async let second = asker.askPermission(agentName: "Two")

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
            try await A2AToolQuestionAsker(responder: responder).askPermission(agentName: "Geo Agent")
        }

        // Then
        XCTAssertFalse(hasExpired.withValue { $0 })
        await controller.cancel()
    }

    // MARK: - Private

    private func makeContext(asking responder: RecordingQuestionResponder) -> A2AToolContext {
        let asker = A2AToolQuestionAsker(responder: responder)
        return Fixtures.makeContext(
            transport, answerQuestions: { try await asker.answers(to: $1, agentName: $0) }
        )
    }

    private func call(_ context: A2AToolContext) async throws -> A2AToolResult {
        try Fixtures.decode(await A2ACallAgentTool(context: context).execute(arguments: Fixtures.call))
    }
}

//
//  A2AToolTurnTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How long a call waits for its agent, what a wait that ends early keeps, and the JSON it answers.
@MainActor
final class A2AToolTurnTests: XCTestCase {
    private var transport: MockA2ATransport!

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://a2a-tools.test")!)
    }

    // MARK: - Tests — Timeouts

    func test_run_streamRunsPastTheTimeout_keepsTheTaskAndWhatArrived() async throws {
        // Given
        let frames = A2AFixtures.streamFrames.prefix(2).map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))

        // When
        let result = try await makeTurn(.stream, timeoutSeconds: 1).run(Self.message)

        // Then
        XCTAssertEqual(result.error?.code, "timeout")
        XCTAssertEqual(result.taskId, A2AFixtures.taskID)
        XCTAssertEqual(result.contextId, A2AFixtures.contextID)
        XCTAssertEqual(result.state, .working)
        XCTAssertNil(result.finalResponse)
        XCTAssertEqual(result.artifacts.count, 1)
        XCTAssertTrue(result.openInAgentChat)
    }

    func test_run_timeoutBeforeAnyAnswer_isAFailedCallInBothWaitModes() async throws {
        for (wait, method) in [(A2AToolWaitMode.stream, "SendStreamingMessage"), (.returnValue, "SendMessage")] {
            // Given
            transport.respond(to: method, with: .stall)

            // When
            let result = try await makeTurn(wait, timeoutSeconds: 1).run(Self.message)

            // Then
            XCTAssertEqual(result.error?.code, "timeout", method)
            XCTAssertEqual(result.state, .failed, method)
            XCTAssertEqual(result.taskId, "", method)
        }
    }

    func test_fold_pollingGaveUp_keepsTheStateTheTaskWasSeenIn() {
        // Given
        let started: [A2ATurnEvent] = [.taskStarted(id: "task-1", contextID: "ctx-1"), .stateChanged(.working)]

        // When
        let result = A2AToolResult.fold(started + [.failed(.timedOut)])

        // Then
        XCTAssertEqual(result.error?.code, "timeout")
        XCTAssertEqual(result.state, .working)
        XCTAssertTrue(result.openInAgentChat)
    }

    func test_naming_directReply_isGivenNoTask() {
        // Given
        let reply = A2AToolResult.fold([.message(Self.message), .finished(.completed)])

        // When
        let result = reply.naming(taskId: "task-1", contextId: "ctx-1", lastState: .inputRequired)

        // Then
        XCTAssertEqual(result.taskId, "")
        XCTAssertEqual(result.contextId, "ctx-1")
        XCTAssertEqual(result.state, .completed)
    }

    func test_run_hugeTimeout_isBoundedAndAnswers() async throws {
        // Given
        transport.respond(
            to: "SendStreamingMessage", with: .stream(events: A2AFixtures.streamFrames.map(A2AFixtures.result))
        )

        // When
        let result = try await makeTurn(.stream, timeoutSeconds: .max).run(Self.message)

        // Then
        XCTAssertEqual(result.state, .completed)
        XCTAssertNil(result.error)
    }

    func test_run_cancelledWait_endsAtOnceAndClosesTheStream() async throws {
        for timeoutSeconds in [nil, 60] {
            // Given
            transport = MockA2ATransport(baseURL: URL(string: "https://a2a-tools.test")!)
            transport.respond(
                to: "SendStreamingMessage",
                with: .openStream(events: A2AFixtures.streamFrames.prefix(1).map(A2AFixtures.result))
            )
            let turn = makeTurn(.stream, timeoutSeconds: timeoutSeconds)
            let delivered = transport.expectationForDelivery(to: "SendStreamingMessage")
            let running = Task { try await turn.run(Self.message) }
            await fulfillment(of: [delivered], timeout: 5)

            // When
            running.cancel()

            // Then
            do {
                _ = try await running.value
                XCTFail("Expected cancellation")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
            XCTAssertGreaterThan(transport.cancelledStreamCount, 0)
        }
    }

    // MARK: - Tests — Returning early

    func test_run_waitReturn_asksTheAgentToAnswerWithoutFinishing() async throws {
        // Given
        let running = A2AFixtures.taskResult("working", artifactText: "Working")
        transport.respond(to: "SendMessage", with: A2AToolsFixtures.sent(running))

        // When
        let result = try await makeTurn(.returnValue).run(Self.message)

        // Then
        XCTAssertEqual(result.state, .working)
        XCTAssertEqual(result.taskId, A2AFixtures.taskID)
        let configuration = transport.requests(for: "SendMessage").first?.envelope?.parameter("configuration")
        guard case .object(let fields)? = configuration else { return XCTFail("Expected a configuration") }
        XCTAssertEqual(fields["returnImmediately"]?.bool, true)
    }

    func test_run_waitReturnDirectReply_leavesOutTheReasoning() async throws {
        // Given
        let reply = ##"""
        {"message": {"messageId": "msg-uuid", "contextId": "context-uuid", "role": "ROLE_AGENT", "parts": [
          {"text": "Let me think.", "metadata": {"\##(KagentTurnEventMapper.thoughtKey)": true}}, {"text": "Hi."}]}}
        """##
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(reply)))

        // When
        let result = try await makeTurn(.returnValue).run(Self.message)

        // Then
        XCTAssertEqual(result.finalResponse, "Hi.")
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.contextId, A2AFixtures.contextID)
    }

    // MARK: - Tests — Payload

    func test_payload_startsWithTheIdsAndStateAndDecodesWhole() throws {
        // Given
        let result = A2AToolResult.fold([
            .taskStarted(id: "task-1", contextID: "ctx-1"),
            .textReplaced(id: "artifact", text: String(repeating: "a", count: 20_000)),
            .finished(.completed)
        ])

        // When
        let text = try A2AToolPayload.encode(result)

        // Then
        XCTAssertTrue(text.prefix(200).contains(#""taskId":"task-1""#))
        XCTAssertTrue(text.prefix(200).contains(#""state":"completed""#))
        XCTAssertEqual(try JSONDecoder().decode(A2AToolResult.self, from: Data(text.utf8)), result)
    }

    func test_file_largeInlineBytes_areNamedWithoutTheirContent() {
        // Given
        func file(_ count: Int) -> A2AToolFile {
            A2AToolFile(file: A2AFilePart(
                content: .bytes(Data(count: count)), filename: "map.png", mediaType: "image/png", metadata: [:]
            ))
        }

        // Then
        XCTAssertNotNil(file(A2AToolFile.maximumInlineBytes).base64)
        XCTAssertNil(file(A2AToolFile.maximumInlineBytes + 1).base64)
        XCTAssertEqual(file(A2AToolFile.maximumInlineBytes + 1).filename, "map.png")
    }

    // MARK: - Private

    private nonisolated static var message: A2AMessage {
        A2AMessage(messageID: "m1", contextID: "", text: "Hello")
    }

    private func makeTurn(_ wait: A2AToolWaitMode, timeoutSeconds: Int? = nil) -> A2AToolTurn {
        A2AToolTurn(
            repository: A2AToolsFixtures.makeRepository(transport, streaming: true),
            wait: wait, timeoutSeconds: timeoutSeconds
        )
    }
}

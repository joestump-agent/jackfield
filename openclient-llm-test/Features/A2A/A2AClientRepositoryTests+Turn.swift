//
//  A2AClientRepositoryTests+Turn.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The turn operations of `A2AClientRepository` over the mock server: the stream an agent sends,
/// and the polling one that does not stream is read by instead.
@MainActor
extension A2AClientRepositoryTests {
    // MARK: - Tests — Streams

    func test_streamMessage_specificationFrames_mapToTurnEventsAndCloseTheStream() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))

        // When
        let stream = try await repository.streamMessage(Self.request)
        let events = await A2AClientRepositoryTests.collect(stream)

        // Then
        XCTAssertEqual(events, [
            .taskStarted(id: A2AFixtures.taskID, contextID: A2AFixtures.contextID),
            .stateChanged(.working),
            .textReplaced(id: "artifact-uuid", text: "# Climate Change Report\n\n"),
            .textAppended(id: "artifact-uuid", text: "The planet is warming."),
            .stateChanged(.completed),
            .statusTimestamp(Date(timeIntervalSince1970: 1_761_647_400)),
            .finished(.completed)
        ])
        // The turn ended on a terminal state, so the client closed the stream itself.
        XCTAssertEqual(transport.cancelledStreamCount, 1)
        let request = try XCTUnwrap(transport.requests(for: "SendStreamingMessage").first)
        XCTAssertEqual(request.header("A2A-Version"), "1.0")
        XCTAssertEqual(request.header("Accept"), "text/event-stream")
    }

    func test_streamMessage_directReply_isTheMessageAndACompleteTurn() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let reply = [A2AFixtures.result(A2AFixtures.messageResult)]
        transport.respond(to: "SendStreamingMessage", with: .stream(events: reply))

        // When
        let stream = try await repository.streamMessage(Self.request)
        let events = await A2AClientRepositoryTests.collect(stream)

        // Then
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events.first, .taskStarted(id: "msg-uuid", contextID: "context-uuid"))
        XCTAssertEqual(events[1], .message(A2AClientRepositoryTests.directReply))
        XCTAssertEqual(events.last, .finished(.completed))
    }

    func test_streamMessage_streamThatEndsBeforeTheTaskSettles_finishesInItsLastState() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let frames = [A2AFixtures.streamFrames[0], A2AFixtures.streamFrames[1]].map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .stream(events: frames))

        // When
        let stream = try await repository.streamMessage(Self.request)
        let events = await A2AClientRepositoryTests.collect(stream)

        // Then
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events.last, .finished(.working))
    }

    func test_streamMessage_refusedByAnAgentThatDoesNotStream_throwsUnsupportedOperation() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        transport.respond(to: "SendStreamingMessage", with: .json(status: 400, body: A2AFixtures.failure(code: -32004)))

        // When / Then
        await assertThrowsEqual(try await repository.streamMessage(Self.request), .unsupportedOperation)
    }

    func test_streamMessage_streamThatFails_keepsWhatArrivedAndFails() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let frames = [A2AFixtures.result(A2AFixtures.streamFrames[0]), A2AFixtures.failure(code: -32603)]
        transport.respond(to: "SendStreamingMessage", with: .stream(events: frames))

        // When
        let stream = try await repository.streamMessage(Self.request)
        let events = await A2AClientRepositoryTests.collect(stream)

        // Then
        XCTAssertEqual(
            events,
            [
                .taskStarted(id: A2AFixtures.taskID, contextID: A2AFixtures.contextID),
                .stateChanged(.working),
                .failed(.serverError)
            ]
        )
    }

    func test_subscribeToTask_snapshotThenUpdates_rebuildsAndContinuesTheReply() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let snapshot = #"{"id":"task-uuid","contextId":"context-uuid","status":{"state":"TASK_STATE_WORKING"},"#
            + #""artifacts":[{"artifactId":"artifact-uuid","name":"Report","parts":[{"text":"So far"}]}],"#
            + #""metadata":{"team":"routing"}}"#
        let history = #"{"messageId":"msg-1","contextId":"context-uuid","role":"ROLE_USER","#
            + #""parts":[{"text":"Plan a route"}]},{"messageId":"msg-2","contextId":"context-uuid","#
            + #""taskId":"task-uuid","role":"ROLE_AGENT","parts":[{"text":"I need a destination."}],"#
            + #""metadata":{"note":true}}"#
        let snapshotWithHistory = #"{"task": {\#(snapshot.dropFirst().dropLast()), "history": [\#(history)]}}"#
        let update = #"{"artifactUpdate":{"taskId":"task-uuid","contextId":"context-uuid","append":true,"#
            + #""artifact":{"artifactId":"artifact-uuid","parts":[{"text":" far."}]}}}"#
        let end = A2AFixtures.streamFrames[3]
        transport.respond(to: "SubscribeToTask", with: .stream(events: [
            snapshotWithHistory, update, end
        ].map(A2AFixtures.result)))

        // When
        let stream = try await repository.subscribeToTask(id: A2AFixtures.taskID)
        let events = await A2AClientRepositoryTests.collect(stream)

        // Then
        XCTAssertGreaterThanOrEqual(events.count, 1, "Expected a task snapshot, got \(events)")
        XCTAssertEqual(events.first, .taskStarted(id: A2AFixtures.taskID, contextID: A2AFixtures.contextID))
        XCTAssertGreaterThanOrEqual(events.count, 2, "Expected a message after the snapshot, got \(events)")
        XCTAssertEqual(events[1], .message(A2AMessage(
            messageID: "msg-1",
            contextID: "context-uuid",
            taskID: "",
            role: .user,
            parts: [.text(A2ATextPart(text: "Plan a route", mediaType: "", metadata: [:]))],
            metadata: [:],
            extensions: [],
            referenceTaskIDs: []
        )))
        XCTAssertEqual(events.filter(\.isTextForTesting), [
            .textReplaced(id: "artifact-uuid", text: "So far"),
            .textAppended(id: "artifact-uuid", text: " far.")
        ])
        XCTAssertEqual(events.last, .finished(.completed))
        let request = try XCTUnwrap(transport.requests(for: "SubscribeToTask").first)
        XCTAssertEqual(request.envelope?.stringParameter("id"), A2AFixtures.taskID)
        XCTAssertEqual(request.header("Accept"), "text/event-stream")
    }

    func test_subscribeToTask_taskThatAlreadyEnded_throwsUnsupportedOperation() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        transport.respond(to: "SubscribeToTask", with: .json(status: 400, body: A2AFixtures.failure(code: -32004)))

        // When / Then
        await assertThrowsEqual(try await repository.subscribeToTask(id: A2AFixtures.taskID), .unsupportedOperation)
    }

    // MARK: - Tests — The path a turn takes

    func test_startTurn_agentThatStreams_usesSendStreamingMessage() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let end = [A2AFixtures.streamFrames[3]].map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .stream(events: end))

        // When
        _ = await A2AClientRepositoryTests.collect(try await repository.startTurn(Self.request))

        // Then
        XCTAssertEqual(transport.requests(for: "SendStreamingMessage").count, 1)
        XCTAssertTrue(transport.requests(for: "SendMessage").isEmpty)
        XCTAssertTrue(transport.requests(for: "GetTask").isEmpty)
    }

    func test_startTurn_agentThatDoesNotStream_sendsThenPollsGetTask() async throws {
        // Given
        let clock = A2ATestClock()
        let repository = makeRepository(streaming: false, clock: clock)
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(Self.taskResult("working"))))
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("working"))))
        let done = A2AFixtures.taskResult("completed", artifactText: "Done")
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(done)))

        // When
        let stream = try await repository.startTurn(Self.request)
        let events = await A2AClientRepositoryTests.collect(stream)

        // Then
        XCTAssertEqual(events, [
            .taskStarted(id: A2AFixtures.taskID, contextID: A2AFixtures.contextID),
            .stateChanged(.working),
            .statusTimestamp(A2AClientRepositoryTests.timestamp),
            .stateChanged(.completed),
            .textReplaced(id: "artifact-uuid", text: "Done"),
            .finished(.completed)
        ])
        XCTAssertEqual(transport.requests(for: "SendMessage").count, 1)
        XCTAssertEqual(transport.requests(for: "GetTask").count, 2)
        XCTAssertTrue(transport.requests(for: "SendStreamingMessage").isEmpty)
        XCTAssertEqual(clock.pauseDurations, [A2AClientRepository.pollInterval, A2AClientRepository.pollInterval])
        let send = try XCTUnwrap(transport.requests(for: "SendMessage").first?.envelope)
        XCTAssertEqual(send.parameter("configuration")?.string, nil)
        XCTAssertEqual(send.parameter("configuration"), .object(["returnImmediately": .bool(true)]))
        XCTAssertEqual(transport.requests(for: "GetTask").first?.header("Accept"), "application/json")
    }

    func test_startTurn_pollingTaskThatWaitsForTheUser_endsTheTurnWithoutAskingAgain() async throws {
        // Given
        let clock = A2ATestClock()
        let repository = makeRepository(streaming: false, clock: clock)
        let waiting = #"{"task": \#(A2AFixtures.taskResult("input_required", artifactText: "Waiting"))}"#
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(waiting)))
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(waiting)))

        // When
        let events = await A2AClientRepositoryTests.collect(try await repository.startTurn(Self.request))

        // Then
        XCTAssertEqual(events.last, .finished(.inputRequired))
        XCTAssertTrue(transport.requests(for: "GetTask").isEmpty)
        XCTAssertEqual(clock.pauseDurations, [])
    }

    func test_startTurn_pollingDirectReply_answersTheMessage() async throws {
        // Given
        let repository = makeRepository(streaming: false)
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(A2AFixtures.messageResult)))

        // When
        let events = await A2AClientRepositoryTests.collect(try await repository.startTurn(Self.request))

        // Then
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.first, .message(A2AClientRepositoryTests.directReply))
        XCTAssertEqual(events.last, .finished(.completed))
    }

    func test_startTurn_pollingRunThatOutlivesTheClock_failsTimedOut() async throws {
        // Given
        let clock = A2ATestClock()
        let repository = makeRepository(streaming: false, clock: clock)
        let running = #"{"task": \#(A2AFixtures.taskResult("working", artifactText: "Working"))}"#
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(running)))
        let polled = A2AFixtures.taskResult("working", artifactText: "Working")
        for _ in 0..<900 {
            transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(polled)))
        }
        let limit = Double(A2AClientRepository.maximumPollingDuration.components.seconds)

        // When
        let stream = try await repository.startTurn(Self.request)
        let events = await A2AClientRepositoryTests.collect(stream)

        // Then
        XCTAssertEqual(clock.now, Date(timeIntervalSince1970: 1_761_647_400 + limit))
        XCTAssertEqual(events.last, .failed(.timedOut))
        XCTAssertEqual(transport.requests(for: "GetTask").count, 900)
        XCTAssertEqual(clock.pauseDurations.count, 900)
    }

    func test_startTurn_pollingReadThatFails_failsTheTurn() async throws {
        // Given
        let repository = makeRepository(streaming: false, clock: A2ATestClock())
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(Self.taskResult("working"))))
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.failure(code: -32001)))

        // When
        let events = await A2AClientRepositoryTests.collect(try await repository.startTurn(Self.request))

        // Then
        XCTAssertEqual(events.last, .failed(.taskNotFound))
        XCTAssertEqual(transport.requests(for: "GetTask").count, 1)
    }

    func test_streamMessage_streamThatClosesBeforeTheFirstFrame_failsTheTurn() async throws {
        // Given: the server answers an event stream and says nothing at all.
        let repository = makeRepository(streaming: true)
        transport.respond(to: "SendStreamingMessage", with: .stream(events: []))

        // When
        let stream = try await repository.streamMessage(Self.request)
        let events = await A2AClientRepositoryTests.collect(stream)

        // Then
        XCTAssertEqual(events, [.failed(.transportFailure)])
    }

    func test_streamMessage_cancelledStream_endsWithoutAFinishedEvent() async throws {
        // Given
        let repository = makeRepository(streaming: true)
        let first = A2AFixtures.result(#"{"task": \#(A2AFixtures.taskResult("working"))}"#)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: [first]))
        let stream = try await repository.streamMessage(Self.request)
        let delivery = transport.expectationForDelivery(to: "SendStreamingMessage")
        let firstEvent = expectation(description: "The first frame reaches the turn")
        let collected = Task {
            var events: [A2ATurnEvent] = []
            for await event in stream.events {
                events.append(event)
                if events.count == 1 { firstEvent.fulfill() }
            }
            return events
        }

        // When: the first frame has been mapped, then the stream is cancelled.
        await fulfillment(of: [delivery, firstEvent], timeout: 5)
        stream.cancel()

        // Then: the turn ends without a word more.
        let events = await collected.value
        XCTAssertEqual(events.first, .taskStarted(id: A2AFixtures.taskID, contextID: A2AFixtures.contextID))
        XCTAssertTrue(events.contains { if case .stateChanged(.working) = $0 { true } else { false } })
        XCTAssertFalse(events.contains { if case .finished = $0 { true } else { false } })
    }

    func test_stream_answerThatIsNotAnEventStream_whoseBodyReadFails_mapsTheStatus() async throws {
        // Given: the connection dies while the error body is being read.
        let repository = makeRepository(streaming: true)
        transport.respond(
            to: "SendStreamingMessage",
            with: .jsonThrowing(status: 404, body: "<html>Not here</html>", error: URLError(.networkConnectionLost))
        )

        // When / Then: the status still maps, and no raw transport error escapes as one.
        await assertThrowsEqual(try await repository.streamMessage(Self.request), .httpStatus(code: 404))
    }
}

extension A2ATurnEvent {
    /// Whether the event carries text of the reply.
    var isTextForTesting: Bool {
        switch self {
        case .textAppended, .textReplaced: true
        default: false
        }
    }
}

//
//  A2ATurnEngineScriptedWatchdogTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The watch of a streaming turn that has gone quiet: an A2A stream carries no heartbeat, so a
/// connection dropped without an error would otherwise be waited out to the stream's hour-long
/// idle timeout. The watch asks about the turn's task on a beat and attaches to the task again only
/// when the server says the run moved on past what the stream delivered. The beats here run on an
/// injected interval, and the decisions are taken one at a time by calling the tick, so nothing in
/// the suite waits on the clock.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs, and only read
/// afterwards on the main actor. The unchecked conformance lets the helpers take `async` arguments.
final class A2ATurnEngineScriptedWatchdogTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var transport: MockA2ATransport!
    private var agent: A2AAgentSummary!
    private var conversationsRepository: MockConversationRepository!

    private static let session = A2AContextSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )

    /// A task status timestamp newer than anything the streamed frames said: 2025-10-28T10:30:00Z.
    private static let changedAt = Date(timeIntervalSince1970: 1_761_647_400)

    // MARK: - Setup

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-chat.test")!)
        agent = A2AAgentSummary(
            id: "kagent/coder", namespace: "kagent", name: "coder", description: "Writes code", modelName: nil
        )
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        transport = nil
        agent = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - One beat's decision

    func test_streamWatchdogTick_taskMovedOn_closesTheStreamAndAttachesToTheTask() async throws {
        // Given: a turn streaming on a task, with nothing newer asked about yet.
        let viewModel = try await quietStreamingSUT()

        // When: the server says a status newer than anything the stream delivered.
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(
            ##"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_WORKING""##
                + ##","timestamp":"2025-10-28T10:30:00.000Z"}}"##
        )))
        transport.respond(to: "SubscribeToTask", with: .openStream(events: [
            A2AFixtures.result(##"{"artifactUpdate": {"taskId": "task-uuid", "contextId": "ctx-1","##
                + ##" "artifact": {"artifactId": "art-1", "parts": [{"text": "The whole answer"}]}}}"##),
            A2AFixtures.result(##"{"statusUpdate": {"taskId": "task-uuid", "contextId": "ctx-1""##
                + ##", "status": {"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:30:00.000Z"}}}"##)
        ]))
        let keeps = await viewModel.streamWatchdogTick(for: viewModel.turnGeneration)
        // Counted now: once the turn has ended, the chat asks for the task again to learn its context.
        let asked = transport.requests(for: "GetTask").count
        await waitUntil { viewModel.phase == .idle }

        // Then: the stream was closed without stopping the run, the task attached to again, and
        // the snapshot rebuilt the reply. With no status timestamp spoken yet, the ask fell back
        // to the chat's wider watermark, which was nothing.
        XCTAssertFalse(keeps)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(transport.requests(for: "SubscribeToTask").count, 1)
        XCTAssertTrue(transport.requests(for: "CancelTask").isEmpty)
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "The whole answer"])
        XCTAssertEqual(viewModel.latestActivityAt, Self.changedAt)
        XCTAssertTrue(failureNotices(in: viewModel).isEmpty)
    }

    func test_streamWatchdogTick_taskNotMovedOn_keepsTheStream() async throws {
        // Given: a turn streaming a long tool call that has not advanced.
        let viewModel = try await quietStreamingSUT()

        // When: the server holds a task with no status timestamp to compare with.
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(
            #"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_WORKING"}}"#
        )))
        let keeps = await viewModel.streamWatchdogTick(for: viewModel.turnGeneration)
        await settle()

        // Then: nothing the stream missed, so the connection it has stands.
        XCTAssertTrue(keeps)
        XCTAssertTrue(transport.requests(for: "SubscribeToTask").isEmpty)
        XCTAssertEqual(viewModel.phase, .streaming)
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello"])
    }

    func test_streamWatchdogTick_answerNotNewerThanTheStreamsWatermark_keepsTheStream() async throws {
        // Given: a stream whose frames carried a status, and an answer from before it.
        let viewModel = try await quietStreamingSUT()
        viewModel.streamStatusAt = Self.changedAt

        // When: the server answers with a status older than the stream's own newest.
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(
            ##"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_WORKING""##
                + ##","timestamp":"1970-01-01T00:16:40Z"}}"##
        )))
        let keeps = await viewModel.streamWatchdogTick(for: viewModel.turnGeneration)

        // Then: the ask was narrowed by the stream's own newest timestamp, and an answer no newer
        // than it is not news the stream missed.
        XCTAssertTrue(keeps)
        XCTAssertTrue(transport.requests(for: "SubscribeToTask").isEmpty)
        XCTAssertEqual(viewModel.phase, .streaming)
        XCTAssertNil(viewModel.latestActivityAt)
    }

    func test_streamWatchdogTick_probeFails_keepsTheStreamQuietly() async throws {
        // Given
        let viewModel = try await quietStreamingSUT()

        // When: the server does not answer the ask.
        transport.respond(to: "GetTask", with: .json(status: 500, body: ""))
        let keeps = await viewModel.streamWatchdogTick(for: viewModel.turnGeneration)
        await settle()

        // Then: the stream stands and nothing says the watch failed.
        XCTAssertTrue(keeps)
        XCTAssertTrue(transport.requests(for: "SubscribeToTask").isEmpty)
        XCTAssertEqual(viewModel.phase, .streaming)
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello"])
        XCTAssertTrue(failureNotices(in: viewModel).isEmpty)
    }

    // MARK: - The beat

    func test_quietStream_beatKeepsAsking_andStopsWhenTheTurnIsLeft() async throws {
        // Given: a stream that stays quiet, watched on a short beat, on a named task.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let bareTask = #"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_WORKING"}}"#
        for _ in 0..<30 {
            transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(bareTask)))
        }
        let viewModel = makeViewModel()
        viewModel.streamSilenceInterval = .milliseconds(5)
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }
        viewModel.taskID = "task-uuid"

        // When: the beat has come and gone a few times while frames stayed put.
        await waitUntil { transport.requests(for: "GetTask").count >= 2 }

        // Then: each beat asks the same question, and nothing else happens.
        XCTAssertTrue(transport.requests(for: "SubscribeToTask").isEmpty)
        XCTAssertEqual(viewModel.phase, .streaming)

        // When: the turn is left.
        let watch = viewModel.streamWatchdogTask
        viewModel.send(.newChatTapped)
        await watch?.value
        let asked = transport.requests(for: "GetTask").count
        await settle()

        // Then: the watch is gone and asks nothing more.
        XCTAssertEqual(transport.requests(for: "GetTask").count, asked)
        XCTAssertNil(viewModel.session)
    }

    func test_sceneLeavesForeground_watchStops_andTheReturnRestartsIt() async throws {
        // Given: a streaming turn watched on a short beat.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let viewModel = makeViewModel()
        viewModel.streamSilenceInterval = .milliseconds(5)
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }
        XCTAssertNotNil(viewModel.streamWatchdogTask)

        // When: the app leaves the foreground.
        viewModel.send(.sceneEnteredBackground)
        await waitUntil { viewModel.streamWatchdogTask == nil }

        // Then: the watch is stopped, and the turn still streams.
        XCTAssertEqual(viewModel.phase, .streaming)

        // When: the scene comes back on the stream the return kept.
        viewModel.send(.sceneBecameActive)
        await waitUntil { viewModel.streamWatchdogTask != nil }

        // Then: the watch runs again on the kept stream.
        XCTAssertEqual(viewModel.phase, .streaming)
        XCTAssertTrue(transport.requests(for: "SubscribeToTask").isEmpty)
    }

    // MARK: - Helpers

    private func makeViewModel(
        session: A2AContextSummary? = nil,
        clock: A2ATestClock = A2ATestClock()
    ) -> A2ATurnEngine {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: "kagent",
            supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let repository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return A2ATurnEngine(
            agent: agent,
            session: session ?? A2ATurnEngineScriptedWatchdogTests.session,
            a2aRepository: repository,
            settingsManager: MockSettingsManager(),
            conversationRepository: conversationsRepository
        )
    }

    /// A chat whose turn streams on a named task, with the stream left open and a long silence
    /// interval, so the test can drive one beat at a time.
    private func quietStreamingSUT() async throws -> A2ATurnEngine {
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let viewModel = makeViewModel()
        viewModel.streamSilenceInterval = .seconds(600)
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }
        viewModel.taskID = "task-uuid"
        return viewModel
    }

    private func failureNotices(in viewModel: A2ATurnEngine) -> [String] {
        viewModel.blocks.compactMap { block in
            if case .notice(.failure(_, let message)) = block { return message }
            return nil
        }
    }

    /// Lets tasks that were scheduled run to their end.
    private func settle() async {
        for _ in 0..<400 {
            await Task.yield()
        }
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The view model did not reach the expected state", file: file, line: line)
    }
}

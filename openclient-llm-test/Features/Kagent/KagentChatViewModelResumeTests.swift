//
//  KagentChatViewModelResumeTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How an agent chat keeps up with a run it is not streaming: a turn left for another transcript,
/// a stream that dropped while the app was in the foreground or the background, a wake or a network
/// handoff the scene never reported, and the cap on the catch-ups a chat starts on its own. The
/// turns run over the A2A client on the mock transport, like the rest of the suite.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs, and only read
/// afterwards on the main actor. The unchecked conformance lets the helpers take `async` arguments.
final class KagentChatViewModelResumeTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var transport: MockA2ATransport!
    private var agent: KagentAgentSummary!
    private var conversationsRepository: MockConversationRepository!

    private static let session = KagentSessionSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-chat.test")!)
        agent = KagentAgentSummary(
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

    // MARK: - Tests — Leaving a turn

    func test_newChat_whileATurnStreams_closesTheStreamAndLeavesTheRunGoing() async throws {
        // Given: a turn streaming on a stream the server keeps open.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }

        // When: a new chat is started.
        viewModel.send(.newChatTapped)

        // Then: the stream closed without stopping the run, and the chat is a new one.
        await waitUntil { transport.cancelledStreamCount >= 1 }
        XCTAssertEqual(viewModel.phase, .idle)
        XCTAssertNil(viewModel.session)
        XCTAssertTrue(viewModel.blocks.isEmpty)
        XCTAssertEqual(viewModel.transcript, .notLoaded)
        XCTAssertFalse(viewModel.needsResume)
        XCTAssertTrue(transport.requests(for: "CancelTask").isEmpty)
    }

    func test_openingAnotherSession_whileATurnStreams_leavesTheRunGoing() async throws {
        // Given: a turn streaming on the session's context.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }
        // The other session's transcript, already finished.
        let otherTask = Self.finishedTask(contextID: "ctx-2", reply: "Of the second chat")
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(otherTask)], "nextPageToken": ""}"#
        )))

        // When: another session is opened.
        let other = KagentSessionSummary(
            id: "ctx-2", agentID: "kagent/coder", name: "Second", state: .ready, updatedAt: nil, failureMessage: nil
        )
        viewModel.send(.sessionSelected(other))

        // Then: the chat moved to the other session and read its transcript, and the run it left
        // was not stopped.
        await waitUntil { viewModel.transcript == .loaded }
        XCTAssertEqual(viewModel.session?.id, "ctx-2")
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "Of the second chat"])
        XCTAssertTrue(transport.requests(for: "CancelTask").isEmpty)
    }

    // MARK: - Tests — Catching up with a dropped stream

    func test_streamDrops_inTheForeground_reloadsTheSessionAndAttachesToTheRunStillGoing() async throws {
        // Given: a turn whose stream fails after naming its task, while its run goes on.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: [
            A2AFixtures.result(##"{"task": {"id": "task-uuid", "contextId": "ctx-1", "status": {"state": "TASK_STATE_WORKING"}}}"##),
            A2AFixtures.failure(code: -32000)
        ]))
        // The catch-up reads the session, whose run is still going...
        let running = Self.runningTask(reply: "The whole answer")
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(running)], "nextPageToken": ""}"#
        )))
        // ...and attaching subscribes to it, whose snapshot rebuilds the reply.
        transport.respond(to: "SubscribeToTask", with: .openStream(events: Self.subscriptionFrames))

        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)

        // When: the stream drops while the chat is in front.
        await waitUntil { viewModel.phase == .idle && viewModel.transcript == .loaded && !viewModel.blocks.isEmpty }

        // Then: the turn was caught up: the transcript holds the user's message and the reply the
        // subscription brought, and the run was attached to again.
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "The whole answer"])
        XCTAssertEqual(viewModel.turnOutcome, .completed)
        XCTAssertEqual(transport.requests(for: "ListTasks").count, 1)
        XCTAssertEqual(transport.requests(for: "SubscribeToTask").count, 1)
        XCTAssertFalse(viewModel.needsResume)
        XCTAssertEqual(viewModel.automaticResumeCount, 1)
    }

    func test_streamDrops_runAlreadyFinished_showsTheStoredReplyWithoutAttaching() async throws {
        // Given: a stream that fails after naming its task, and a server whose run already ended.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: [
            A2AFixtures.result(##"{"task": {"id": "task-uuid", "contextId": "ctx-1", "status": {"state": "TASK_STATE_WORKING"}}}"##),
            A2AFixtures.failure(code: -32000)
        ]))
        let finished = Self.finishedTask(reply: "The finished reply")
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(finished)], "nextPageToken": ""}"#
        )))

        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)

        // When: the stream drops and the catch-up reads a session whose run is over.
        await waitUntil { viewModel.phase == .idle && viewModel.transcript == .loaded }

        // Then: the stored reply is shown and nothing attaches.
        XCTAssertTrue(transport.requests(for: "SubscribeToTask").isEmpty)
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "The finished reply"])
        XCTAssertNil(viewModel.turnOutcome)
        XCTAssertFalse(viewModel.needsResume)
    }

    func test_attachingKeepsFailing_stopsTryingOnItsOwn_andKeepsTheStoredReply() async throws {
        // Given: a chat in the foreground whose stream keeps dropping, and a transcript that comes
        // back with the run finished each time.
        let viewModel = makeViewModel()
        let finished = Self.finishedTask(reply: "The stored reply")
        for _ in 0...KagentChatViewModel.maximumAutomaticResumes {
            transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
                #"{"tasks": [\#(finished)], "nextPageToken": ""}"#
            )))
        }

        // When: the stream drops, up to the cap of catch-ups the chat starts on its own.
        var results = [Bool]()
        for _ in 0...KagentChatViewModel.maximumAutomaticResumes {
            results.append(viewModel.turnLostItsStream(failingWith: nil, through: nil))
            await waitUntil { viewModel.transcript == .loaded }
        }

        // Then: the catch-ups reloaded the transcript up to the cap, and the one past it reports
        // instead of trying again.
        XCTAssertEqual(
            results, Array(repeating: true, count: KagentChatViewModel.maximumAutomaticResumes) + [false]
        )
        XCTAssertEqual(viewModel.automaticResumeCount, KagentChatViewModel.maximumAutomaticResumes)
        XCTAssertEqual(transport.requests(for: "ListTasks").count, KagentChatViewModel.maximumAutomaticResumes)
        XCTAssertTrue(viewModel.needsResume)
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "The stored reply"])
    }

    // MARK: - Tests — The background and the wake

    func test_backgroundTimeExpires_closesTheStreamWithoutStoppingTheRun_andCatchesUpOnReturn() async throws {
        // Given: a turn streaming on a named task.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let background = MockStreamingBackgroundUseCase()
        let viewModel = makeViewModel(backgroundUseCase: background)
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }
        viewModel.taskID = "task-uuid"
        // The catch-up reads the session, whose run is still going...
        let running = Self.runningTask(reply: "The whole answer")
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(running)], "nextPageToken": ""}"#
        )))
        // ...and attaching subscribes to it.
        transport.respond(to: "SubscribeToTask", with: .openStream(events: Self.subscriptionFrames))

        // When: the system takes back the time it gave the app in the background.
        background.expire()

        // Then: the stream closed without stopping the run, and the chat waits to catch up.
        XCTAssertEqual(viewModel.phase, .idle)
        XCTAssertTrue(viewModel.needsResume)
        XCTAssertNotNil(viewModel.session)

        // When: the app is in front again.
        viewModel.send(.sceneBecameActive)
        await waitUntil { viewModel.phase == .idle && viewModel.transcript == .loaded && !viewModel.blocks.isEmpty }

        // Then: the chat caught up with the run.
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "The whole answer"])
        XCTAssertEqual(viewModel.turnOutcome, .completed)
        XCTAssertEqual(transport.requests(for: "SubscribeToTask").count, 1)
        XCTAssertFalse(viewModel.needsResume)
    }

    func test_returningFromTheBackground_reattachesTheTurnStillStreaming_andRebuildsTheReply() async throws {
        // Given: a turn streaming on a named task.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }
        viewModel.taskID = "task-uuid"
        transport.respond(to: "SubscribeToTask", with: .openStream(events: Self.subscriptionFrames))

        // When: the app leaves the foreground and comes back.
        viewModel.send(.sceneEnteredBackground)
        await waitUntil { viewModel.streamWatchdogTask == nil }
        viewModel.send(.sceneBecameActive)

        // Then: the turn re-attached to its run, and the snapshot rebuilt the reply.
        await waitUntil { viewModel.phase == .idle && !viewModel.blocks.isEmpty }
        XCTAssertEqual(transport.requests(for: "SubscribeToTask").count, 1)
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "The whole answer"])
        XCTAssertEqual(viewModel.turnOutcome, .completed)
    }

    func test_sceneBecameActiveAgain_withoutTheBackground_keepsTheTurnStreaming() async throws {
        // Given: a turn streaming, the app never having left the foreground.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }

        // When: the scene reports becoming active again.
        viewModel.send(.sceneBecameActive)

        // Then: the turn keeps streaming on the stream it has.
        XCTAssertEqual(viewModel.phase, .streaming)
        XCTAssertTrue(transport.requests(for: "SubscribeToTask").isEmpty)
        XCTAssertNotNil(viewModel.streamWatchdogTask)
    }

    func test_connectionMayHaveDropped_withoutTheBackground_reattachesTheTurnStillStreaming() async throws {
        // Given: a turn streaming on a named task, in the foreground.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }
        viewModel.taskID = "task-uuid"
        transport.respond(to: "SubscribeToTask", with: .openStream(events: Self.subscriptionFrames))

        // When: the connection may have dropped without the scene moving.
        viewModel.send(.connectionMayHaveDropped)

        // Then: the turn re-attached to the run, like on a return from the background.
        await waitUntil { viewModel.phase == .idle && !viewModel.blocks.isEmpty }
        XCTAssertEqual(transport.requests(for: "SubscribeToTask").count, 1)
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "The whole answer"])
    }

    func test_connectionMayHaveDropped_whileTheSceneIsInBackground_waitsForItsReturn() async throws {
        // Given: a streaming turn while the scene is in the background.
        transport.respond(to: "SendStreamingMessage", with: .stall)
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .streaming }
        viewModel.taskID = "task-uuid"
        viewModel.send(.sceneEnteredBackground)
        await waitUntil { viewModel.streamWatchdogTask == nil }
        transport.respond(to: "SubscribeToTask", with: .openStream(events: Self.subscriptionFrames))

        // When: the connection may have dropped while the scene stays in the background.
        viewModel.send(.connectionMayHaveDropped)

        // Then: nothing is asked of the server until the scene comes back.
        XCTAssertTrue(transport.requests(for: "SubscribeToTask").isEmpty)
        XCTAssertEqual(viewModel.phase, .streaming)

        // When: the app comes back.
        viewModel.send(.sceneBecameActive)
        await waitUntil { viewModel.phase == .idle && !viewModel.blocks.isEmpty }
        XCTAssertEqual(transport.requests(for: "SubscribeToTask").count, 1)
    }

    // MARK: - Tests — The session's activity

    func test_checkSessionActivity_readsTheTranscriptAgainWhenTheSessionMovedOn() async throws {
        // Given: a chat whose transcript is loaded, and a session that moved on since.
        let oldTask = Self.timestampedTask(timestamp: "2025-10-28T10:30:00.000Z", reply: "The first reply")
        let newTask = Self.timestampedTask(timestamp: "2025-10-28T10:31:00.000Z", reply: "The second reply")
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(oldTask)], "nextPageToken": ""}"#
        )))
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(newTask)], "nextPageToken": ""}"#
        )))
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(newTask)], "nextPageToken": ""}"#
        )))
        let viewModel = makeViewModel()
        viewModel.send(.viewAppeared)
        await waitUntil { viewModel.transcript == .loaded }
        let firstLoadAt = try XCTUnwrap(viewModel.latestActivityAt)

        // When: the chat asks whether the session moved on.
        viewModel.checkSessionActivity()
        await waitUntil { viewModel.latestActivityAt != firstLoadAt && !viewModel.isCheckingActivity }

        // Then: the newest status timestamp was kept, and the transcript was read again.
        await waitUntil { transport.requests(for: "ListTasks").count == 3 }
        XCTAssertEqual(viewModel.blocks.map(\.text).compactMap { $0 }, ["Hello", "The second reply"])
    }

    // MARK: - Helpers

    private func makeViewModel(
        session: KagentSessionSummary? = nil,
        conversation: Conversation? = nil,
        backgroundUseCase: MockStreamingBackgroundUseCase = MockStreamingBackgroundUseCase(),
        clock: A2ATestClock = A2ATestClock()
    ) -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: "kagent",
            supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let repository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent,
            session: session ?? KagentChatViewModelResumeTests.session,
            conversation: conversation,
            a2aRepository: repository,
            settingsManager: MockSettingsManager(),
            backgroundUseCase: backgroundUseCase,
            conversationRepository: conversationsRepository
        )
    }

    /// The frames a subscription to a still-running task brings: the reply's text, then the state
    /// that ends the turn.
    private static var subscriptionFrames: [String] {
        let text = A2AFixtures.result(##"{"artifactUpdate": {"taskId": "task-uuid", "contextId": "ctx-1","##
            + ##" "artifact": {"artifactId": "art-1", "parts": [{"text": "The whole answer"}]}}}"##)
        let end = A2AFixtures.result(##"{"statusUpdate": {"taskId": "task-uuid", "contextId": "ctx-1""##
            + ##", "status": {"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:31:00.000Z"}}}"##)
        return [text, end]
    }

    /// A task whose run is still going, with the user's message in its history and a reply in its
    /// only artifact.
    private static func runningTask(reply: String) -> String {
        task(state: "TASK_STATE_WORKING", contextID: "ctx-1", reply: reply)
    }

    /// A task whose run finished, with the user's message in its history and the reply in its only
    /// artifact.
    private static func finishedTask(contextID: String = "ctx-1", reply: String) -> String {
        task(state: "TASK_STATE_COMPLETED", contextID: contextID, reply: reply)
    }

    /// A finished task dated with a given timestamp.
    private static func timestampedTask(timestamp: String, reply: String) -> String {
        ##"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_COMPLETED","timestamp":"\##(timestamp)"}"##
            + ##","artifacts":[{"artifactId":"art-1","name":"Reply","parts":[{"text": "\##(reply)"}]}]"##
            + ##","history":[{"messageId":"m1","contextId":"ctx-1","role":"ROLE_USER","parts":[{"text":"Hello"}]}]"##
            + ##","metadata":{}}"##
    }

    private static func task(state: String, contextID: String, reply: String) -> String {
        ##"{"id":"task-uuid","contextId":"\##(contextID)","status":{"state":"\##(state)","timestamp":"2025-10-28T10:30:00.000Z"}"##
            + ##","artifacts":[{"artifactId":"art-1","name":"Reply","parts":[{"text": "\##(reply)"}]}]"##
            + ##","history":[{"messageId":"m1","contextId":"\##(contextID)","role":"ROLE_USER","parts":[{"text":"Hello"}]}]"##
            + ##","metadata":{}}"##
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

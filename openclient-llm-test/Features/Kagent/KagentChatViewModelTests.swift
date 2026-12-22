//
//  KagentChatViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// `KagentChatViewModel` over the A2A client on the mock transport: a turn sent, streamed, stopped,
/// mirrored into the local conversation, and read back from the server's tasks.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs, and only read
/// afterwards on the main actor. The unchecked conformance lets the helpers take `async` arguments.
final class KagentChatViewModelTests: XCTestCase, @unchecked Sendable {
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

    // MARK: - Tests — Sending

    func test_send_streamsTheTurnAndShowsTheReply() async throws {
        // Given: an agent that streams answers the turn with the specification's frames.
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && viewModel.blocks.count >= 2 }

        // Then: the user's message is shown, and the reply is the artifact's text.
        guard case .userMessage(_, let text, _) = viewModel.blocks.first else {
            return XCTFail("Expected a user message, got \(viewModel.blocks)")
        }
        XCTAssertEqual(text, "Plan a route")
        let reply = viewModel.blocks.compactMap { block -> String? in
            if case .agentText(_, let text, _, _, _) = block { return text }
            return nil
        }.joined()
        XCTAssertTrue(reply.contains("# Climate Change Report"))
        XCTAssertTrue(reply.contains("The planet is warming."))
        XCTAssertEqual(viewModel.turnOutcome, .completed)
    }

    func test_send_anAgentThatStreamsIsSentWithSendStreamingMessage() async throws {
        // Given
        let frames = [A2AFixtures.streamFrames[0], A2AFixtures.streamFrames[3]].map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle }

        // Then: the streaming send carried the message under the context the chat is on.
        XCTAssertFalse(transport.requests(for: "SendStreamingMessage").isEmpty)
        XCTAssertTrue(transport.requests(for: "SendMessage").isEmpty)
        let envelope = try XCTUnwrap(transport.requests(for: "SendStreamingMessage").first?.envelope)
        XCTAssertEqual(envelope.stringParameter("tenant"), "kagent")
        guard case .object(let message)? = envelope.parameter("message") else {
            return XCTFail("Expected a message")
        }
        XCTAssertEqual(message["contextId"], .string("ctx-1"))
    }

    func test_send_anAgentThatDoesNotStreamIsSentThenPolled() async throws {
        // Given: an agent whose card says it does not stream is sent, then its task is polled.
        let clock = A2ATestClock()
        transport.respond(
            to: "SendMessage",
            with: .json(body: A2AFixtures.result(#"{"task": \#(A2AFixtures.taskResult("working"))}"#))
        )
        transport.respond(
            to: "GetTask",
            with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed", artifactText: "Done")))
        )
        let viewModel = makeViewModel(supportsStreaming: false, clock: clock)

        // When
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !viewModel.blocks.contains { $0.isStreamingForTesting } }

        // Then
        let sendCount = transport.requests(for: "SendMessage").count
        let getCount = transport.requests(for: "GetTask").count
        XCTAssertEqual(sendCount, 1, "SendMessage count=\(sendCount) GetTask count=\(getCount)")
        XCTAssertNil(viewModel.turnFailure, "Turn failed: \(String(describing: viewModel.turnFailure))")
        XCTAssertFalse(getCount == 0, "GetTask empty; outcome=\(String(describing: viewModel.turnOutcome))")
        XCTAssertTrue(transport.requests(for: "SendStreamingMessage").isEmpty)
        let reply = viewModel.blocks.compactMap { block -> String? in
            if case .agentText(_, let text, _, _, _) = block { return text }
            return nil
        }.joined()
        XCTAssertTrue(reply.contains("Done"))
    }

    // MARK: - Tests — Stopping

    func test_stop_cancelsTheRunningTask() async throws {
        // Given: a turn that is still streaming when it is stopped.
        let frames = [A2AFixtures.streamFrames[0], A2AFixtures.streamFrames[1]].map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("cancelled"))))
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.taskID != nil }

        // When
        viewModel.send(.stopTapped)
        await waitUntil { !transport.requests(for: "CancelTask").isEmpty }

        // Then: the stop cancelled the task by its id.
        let envelope = try XCTUnwrap(transport.requests(for: "CancelTask").first?.envelope)
        XCTAssertEqual(envelope.stringParameter("id"), A2AFixtures.taskID)
    }

    // MARK: - Tests — Transcript and mirror

    func test_finishedTurn_mirrorsTheTranscriptIntoTheConversation() async throws {
        // Given
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        let viewModel = makeViewModel(
            conversation: Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        )

        // When
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { !conversationsRepository.savedConversations.isEmpty }

        // Then: the local conversation holds the turn's messages.
        let saved = try XCTUnwrap(conversationsRepository.savedConversations.first)
        XCTAssertEqual(saved.modelId, Conversation.agentModelID(for: "kagent/coder"))
        XCTAssertFalse(saved.messages.isEmpty)
        XCTAssertTrue(saved.messages.contains { $0.role == .user })
        XCTAssertTrue(saved.messages.contains { $0.role == .assistant })
    }

    func test_viewAppeared_readsTheTranscriptFromTheContextsTasks() async throws {
        // Given: a chat opened on a context whose task holds a user message and a reply.
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: UUID(), agentID: "kagent/coder", sessionID: nil, contextID: "ctx-1"
            )
        ]
        let task = #"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_COMPLETED","#
            + #""timestamp":"2025-10-28T10:30:00.000Z"},"artifacts":[{"artifactId":"art-1","name":"Reply","#
            + #""parts":[{"text":"The reply"}]}],"history":[{"messageId":"m1","contextId":"ctx-1","#
            + #""role":"ROLE_USER","parts":[{"text":"Hello"}]}],"metadata":{}}"#
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(task)], "nextPageToken": ""}"#
        )))
        let viewModel = makeViewModel(session: Self.session)

        // When
        viewModel.send(.viewAppeared)
        await waitUntil { viewModel.transcript == .loaded && !viewModel.blocks.isEmpty }

        // Then: the transcript shows the user's message and the reply.
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .userMessage(_, let text, _) = block else { return false }
            return text == "Hello"
        })
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .agentText(_, let text, _, _, _) = block else { return false }
            return text == "The reply"
        })
    }

    func test_viewAppeared_reopenKeepsThinkingToolsAndReplyApart() async throws {
        // Given: a context whose task holds a user message, and an artifact with a thought part,
        // a tool call with its result, and the reply text.
        let task = #"{"id":"task-uuid","contextId":"ctx-1","#
            + #""status":{"state":"TASK_STATE_COMPLETED","timestamp":"2025-10-28T10:30:00.000Z"},"#
            + #""artifacts":[{"artifactId":"art-1","name":"Reply","parts":["#
            + #"{"text":"Weighing the options","metadata":{"kagent.dev/a2a/thought":true}},"#
            + #"{"data":{"id":"call-1","name":"get_weather","args":{"city":"Paris"}},"metadata":"#
            + #"{"kagent.dev/a2a/part-type":"function_call"}},"#
            + #"{"data":{"id":"call-1","name":"get_weather","response":{"temp":18}},"metadata":"#
            + #"{"kagent.dev/a2a/part-type":"function_response"}},"#
            + #"{"text":"It is 18°."}]}],"#
            + #""history":[{"messageId":"m1","contextId":"ctx-1","role":"ROLE_USER","#
            + #""parts":[{"text":"Hello"}]}],"#
            + #""metadata":{}}"#
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(task)], "nextPageToken": ""}"#
        )))
        let viewModel = makeViewModel(session: Self.session)

        // When
        viewModel.send(.viewAppeared)
        await waitUntil { viewModel.transcript == .loaded && !viewModel.blocks.isEmpty }

        // Then: the user's message, the thinking, the reply text, and the tool with its result all
        // read back apart, the way the turn streamed.
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .userMessage(_, let text, _) = block else { return false }
            return text == "Hello"
        })
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .thought(_, let text) = block else { return false }
            return text == "Weighing the options"
        })
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .agentText(_, let text, _, _, _) = block else { return false }
            return text == "It is 18°."
        })
        var toolFound = false
        for block in viewModel.blocks {
            guard case .tool(let row) = block else { continue }
            XCTAssertEqual(row.activity.name, "get_weather")
            XCTAssertEqual(row.activity.response, #"{"temp":18}"#)
            toolFound = true
        }
        XCTAssertTrue(toolFound, "Expected a tool row, got \(viewModel.blocks)")
    }

    // MARK: - Tests — The first turn of a new chat

    func test_send_newChatWhoseGetTaskFails_learnsTheContextFromTheFirstFrame() async throws {
        // Given: a new chat with no session, an agent that streams the task's first frame, and a
        // GetTask that never answers: the context has to come from the frame, not the read.
        transport.respond(to: "GetTask", with: .failure(URLError(.notConnectedToInternet)))
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        let viewModel = makeViewModel(session: nil)

        // When
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !conversationsRepository.savedConversations.isEmpty }

        // Then: the chat is keyed by the context the first frame named, the session exists while
        // the run is caught up on, and the binding names the context, so the next turn opens the
        // same server context instead of a new one.
        XCTAssertEqual(viewModel.agentContextID, "context-uuid")
        XCTAssertEqual(viewModel.session?.id, "context-uuid")
        let binding = try XCTUnwrap(conversationsRepository.agentBindings.first)
        XCTAssertEqual(binding.contextID, "context-uuid")
        XCTAssertNil(binding.sessionID)
    }

    func test_send_firstFrameNamesTheContext_beforeTheTurnEnds() async throws {
        // Given: a new chat whose first turn streams a task frame.
        let frames = [A2AFixtures.streamFrames[0], A2AFixtures.streamFrames[1]].map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        let viewModel = makeViewModel(session: nil)

        // When
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.taskID != nil }

        // Then: the session is the context the first frame named, so a stream that closes mid-reply
        // is caught up on it instead of reading as interrupted.
        XCTAssertEqual(viewModel.session?.id, "context-uuid")
        XCTAssertEqual(viewModel.agentContextID, "context-uuid")
    }

    func test_kagentEvents_userMessageAddsNoRowsOfItsOwn() {
        // Given: a user message, as a task snapshot's history carries it, and the agent's reply.
        let userMessage = A2AMessage(messageID: "m1", contextID: "ctx-1", text: "Hello")
        let agentMessage = A2AMessage(
            messageID: "m2", contextID: "ctx-1", taskID: "", role: .agent,
            parts: [.text(A2ATextPart(text: "Hi.", mediaType: "text/plain", metadata: [:]))],
            metadata: [:], extensions: [], referenceTaskIDs: []
        )

        // When / Then: the chat shows what the user sent as its own row, so a user message in a
        // snapshot brings no events that would render it a second time, as the agent's.
        XCTAssertEqual(KagentChatViewModel.kagentEvents(from: .message(userMessage)), [])
        XCTAssertEqual(
            KagentChatViewModel.kagentEvents(from: .message(agentMessage)),
            [.textReplaced(id: "m2", text: "Hi.")]
        )
    }

    // MARK: - Helpers

    private func makeViewModel(
        session: KagentSessionSummary? = KagentChatViewModelTests.session,
        conversation: Conversation? = nil,
        supportsStreaming: Bool = true,
        clock: A2ATestClock? = A2ATestClock()
    ) -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: "kagent",
            supportsStreaming: supportsStreaming
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = clock ?? A2ATestClock()
        let repository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent,
            session: session,
            conversation: conversation,
            a2aRepository: repository,
            conversationRepository: conversationsRepository
        )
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

extension KagentChatBlock {
    /// Whether the block is a row whose text is still being written.
    var isStreamingForTesting: Bool {
        guard case .agentText(_, _, let isStreaming, _, _) = self else { return false }
        return isStreaming
    }
}

//
//  A2ATurnEngineUsageTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The usage plugin: the tokens a turn used ride the task and artifact metadata, are reported as
/// the turn's frames carry them, and are stamped on the last text the agent wrote in it.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class A2ATurnEngineUsageTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var settingsManager: MockSettingsManager!
    private var transport: MockA2ATransport!
    private var conversationsRepository: MockConversationRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )
    private let usage = TokenUsage(promptTokens: 1428, completionTokens: 8, totalTokens: 1436)

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        settingsManager = MockSettingsManager()
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-usage.test")!)
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        settingsManager = nil
        transport = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - Live turns

    func test_turn_reportingItsUsage_putsItOnTheLastTextOfTheTurn() async throws {
        // Given: two text rows with a tool call between them, then what the turn used.
        let call = KagentToolActivity(id: "tools/0", callID: "call-1", name: "search", arguments: "{}", response: nil)
        repository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "task-1"), .textReplaced(id: "a", text: "Looking"), .toolCall(call),
            .textReplaced(id: "b", text: "Found it"), .usageReported(usage), .finished(.completed)
        ])
        let sut = makeSUT()

        // When
        sut.send(.draftChanged("Find it"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(sut.blocks.count, 4)
        XCTAssertEqual(sut.blocks[1], .agentText(id: "task-1:a", text: "Looking", isStreaming: false))
        XCTAssertEqual(sut.blocks[3], .agentText(id: "task-1:b", text: "Found it", isStreaming: false, usage: usage))
    }

    func test_turnUsage_isStampedOnTheLastAgentText() async throws {
        // Given: a turn whose agent message reports the tokens it used.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: usageTurnFrames()))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !viewModel.blocks.isEmpty }

        // Then: the last agent text carries the turn's usage.
        let lastAgentText = viewModel.blocks.last { block in
            if case .agentText = block { return true }
            return false
        }
        guard case .agentText(_, _, _, _, let stamped)? = lastAgentText else {
            return XCTFail("Expected an agent text block, got \(viewModel.blocks)")
        }
        XCTAssertEqual(stamped?.promptTokens, 10)
        XCTAssertEqual(stamped?.completionTokens, 20)
        XCTAssertEqual(stamped?.totalTokens, 30)
    }

    func test_turn_reportingUsageWithoutAnyText_leavesTheTurnBeforeItAlone() async throws {
        // Given: a first turn whose reply shows its usage.
        repository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "task-1"), .textReplaced(id: "a", text: "One"), .usageReported(usage),
            .finished(.completed)
        ])
        let sut = makeSUT()
        sut.send(.draftChanged("First"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // When: the next turn counts its tokens and writes nothing.
        let later = TokenUsage(promptTokens: 9000, completionTokens: 1, totalTokens: 9001)
        repository.willStream(events: [.usageReported(later), .finished(.completed)])
        sut.send(.draftChanged("Second"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.blocks.count == 3 }

        // Then
        XCTAssertEqual(sut.blocks[1], .agentText(id: "task-1:a", text: "One", isStreaming: false, usage: usage))
    }

    // MARK: - Stored transcripts

    func test_reopen_storedTranscript_keepsTheTimesAndTheUsageTheServerGave() async throws {
        // Given
        let asked = Date(timeIntervalSince1970: 1_797_363_418)
        let answered = Date(timeIntervalSince1970: 1_797_363_424)
        repository.willLoad(transcript: [
            .message(id: "user-1", role: .user, text: "Find it", sentAt: asked),
            .message(id: "reply", role: .agent, text: "Found it", sentAt: answered, usage: usage)
        ], for: session.id)
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertEqual(sut.blocks, [
            .userMessage(id: "user-1", text: "Find it", sentAt: asked),
            .agentText(id: "reply", text: "Found it", isStreaming: false, sentAt: answered, usage: usage)
        ])
    }

    func test_readingATaskBack_stampsTheTurnUsageOnItsReply() async throws {
        // Given: a stored task whose metadata carries the usage and the time its task began.
        let task = #"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_COMPLETED","#
            + #""timestamp":"2025-10-28T10:30:00.000Z"},"artifacts":[{"artifactId":"art-1","name":"Reply","#
            + #""parts":[{"text":"Done"}]}],"history":[{"messageId":"m1","contextId":"ctx-1","#
            + #""role":"ROLE_USER","parts":[{"text":"Hello"}]}],"metadata":{"https://kagent.dev/extensions/usage/v1": "#
            + #"{"inputTokens":4,"outputTokens":6,"totalTokens":10},"#
            + #""kagent.dev/a2a/task-created-at":"2025-10-28T10:29:00.000Z"}}"#
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(task)], "nextPageToken": ""}"#
        )))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.viewAppeared)
        await waitUntil { viewModel.transcript == .loaded && !viewModel.blocks.isEmpty }

        // Then: the reply carries the usage, timed by how long the task ran.
        let reply = viewModel.blocks.last { block in
            if case .agentText = block { return true }
            return false
        }
        guard case .agentText(_, _, _, _, let stamped)? = reply else {
            return XCTFail("Expected an agent text block, got \(viewModel.blocks)")
        }
        XCTAssertEqual(stamped?.totalTokens, 10)
        XCTAssertEqual(stamped?.generationSeconds, 60)
    }

    // MARK: - Mirrored

    func test_mirroredReply_carriesTheTurnUsage() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: usageTurnFrames()))
        let viewModel = makeViewModel(
            conversation: Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        )

        // When
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { !conversationsRepository.savedConversations.isEmpty }

        // Then: the mirrored assistant message holds the turn's usage.
        let saved = try XCTUnwrap(conversationsRepository.savedConversations.first)
        let assistant = saved.messages.first { $0.role == .assistant }
        XCTAssertEqual(assistant?.tokenUsage?.totalTokens, 30)
    }

    // MARK: - Setting

    func test_showsTokenUsage_followsTheSetting_eachTimeTheChatAppears() {
        // Given
        settingsManager.showTokenUsage = false
        let sut = makeSUT()
        XCTAssertFalse(sut.showsTokenUsage)

        // When
        settingsManager.showTokenUsage = true
        sut.send(.viewAppeared)

        // Then
        XCTAssertTrue(sut.showsTokenUsage)
    }

    // MARK: - Helpers

    private func makeSUT(session: KagentSessionSummary? = nil) -> A2ATurnEngine {
        repository.willCreate(session: self.session)
        return A2ATurnEngine(
            agent: agent, session: session, repository: repository, settingsManager: settingsManager,
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    private func usageTurnFrames() -> [String] {
        let task = A2AFixtures.taskID
        let taskStarted = #"{"task": {"id": "\#(task)", "contextId": "ctx-1", "status": {"state": "TASK_STATE_WORKING"}}}"#
        let reply = #"{"message": {"messageId": "msg-u", "contextId": "ctx-1", "taskId": "\#(task)", "#
            + #""role": "ROLE_AGENT", "parts": [{"text": "Done", "mediaType": "text/plain"}], "#
            + #""metadata": {"https://kagent.dev/extensions/usage/v1": {"inputTokens": 10, "#
            + #""outputTokens": 20, "totalTokens": 30}}}}"#
        let completed = #"{"statusUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "#
            + #""status": {"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:30:00.000Z"}}}"#
        return [taskStarted, reply, completed].map(A2AFixtures.result)
    }

    private func makeViewModel(conversation: Conversation? = nil) -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: "kagent", supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        let clientRepository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent, session: session, conversation: conversation,
            a2aRepository: clientRepository, conversationRepository: conversationsRepository
        )
    }

    /// Yields until `condition` holds, or fails the test after a bound.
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
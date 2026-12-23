//
//  A2ATurnEngineA2UITests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import XCTest
@testable import openclient_llm

/// The A2UI plugin: the agent's interface messages ride an artifact's data part, fold into the
/// chat's surface store, and show as a row of their own where the part arrived.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class A2ATurnEngineA2UITests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var transport: MockA2ATransport!
    private var conversationsRepository: MockConversationRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Dashboards", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    private let basicCatalogID = "https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json"

    private var create: KagentA2UIBatch {
        KagentA2UIBatch(
            id: "artifact-1/a2ui/1",
            messages: [KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("example_surface"))],
            surfaceIDs: ["example_surface"]
        )
    }

    private var update: KagentA2UIBatch {
        KagentA2UIBatch(
            id: "artifact-2/a2ui/0",
            messages: [KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.updateComponents("example_surface"))],
            surfaceIDs: []
        )
    }

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        repository.willCreate(session: session)
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-a2ui.test")!)
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        transport = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_turnEvent_createsTheSurface_andShowsOneRowForIt() throws {
        // Given
        let sut = makeSUT()

        // When: a stream delivers the batch that creates a surface.
        sut.apply(.a2ui(create))

        // Then
        XCTAssertEqual(sut.blocks, [.a2ui(create)])
        XCTAssertEqual(try XCTUnwrap(sut.surfaceStore.surface(id: "example_surface")).surfaceID, "example_surface")
    }

    func test_turnEvent_forABatchThatOnlyUpdates_addsNoRow_andTheSurfaceMovesOn() throws {
        // Given: the surface exists.
        let sut = makeSUT()
        sut.apply(.a2ui(create))

        // When
        sut.apply(.a2ui(update))

        // Then
        XCTAssertEqual(sut.blocks, [.a2ui(create)])
        XCTAssertNotNil(sut.surfaceStore.surface(id: "example_surface"))
    }

    func test_turnEvent_rewritingThePartWithAnotherSurface_showsOneRowForBoth() {
        // Given: a row for the part's first messages.
        let sut = makeSUT()
        sut.apply(.a2ui(create))

        // When: the same part index arrives again with another surface.
        let rewritten = KagentA2UIBatch(
            id: "artifact-1/a2ui/1",
            messages: [KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("other"))],
            surfaceIDs: ["other"]
        )
        sut.apply(.a2ui(rewritten))

        // Then: the row shows both surfaces, and carries the messages last applied.
        XCTAssertEqual(sut.blocks, [.a2ui(KagentA2UIBatch(
            id: "artifact-1/a2ui/1", messages: rewritten.messages, surfaceIDs: ["example_surface", "other"]
        ))])
        XCTAssertNotNil(sut.surfaceStore.surface(id: "example_surface"))
        XCTAssertNotNil(sut.surfaceStore.surface(id: "other"))
    }

    func test_snapshot_deliveringABatchAgain_doesNotRepeatItsRow() {
        // Given
        let sut = makeSUT()
        sut.apply(.a2ui(create))

        // When
        sut.apply(.a2ui(create))

        // Then
        XCTAssertEqual(sut.blocks, [.a2ui(create)])
    }

    func test_streamedTurn_foldsTheBatchesItsEventsBring() async throws {
        // Given
        repository.willStream(events: [.a2ui(create), .a2ui(update), .finished(.completed)])
        let sut = makeSUT()
        sut.send(.draftChanged("Show me the dashboard"))
        sut.send(.sendTapped)

        // When
        await waitUntil { sut.phase == .idle }

        // Then: the user's row, then one row for the surface; the update changed it without a row.
        XCTAssertEqual(sut.blocks.count, 2)
        // The scripted stream rebuilds the part under its own artifact id; the row is the surface.
        XCTAssertEqual(sut.blocks.first?.text, "Show me the dashboard")
        guard case .a2ui(let shown)? = sut.blocks.last else {
            return XCTFail("Expected an A2UI row, got \(sut.blocks)")
        }
        XCTAssertEqual(shown.surfaceIDs, ["example_surface"])
        XCTAssertEqual(shown.messages, create.messages)
        XCTAssertNotNil(sut.surfaceStore.surface(id: "example_surface"))
    }

    func test_load_rebuildsTheSurfacesOfTheStoredTranscript_andForgetsEarlierOnes() async throws {
        // Given: a chat that already built another surface in a turn of its own.
        let sut = makeSUT()
        sut.apply(.a2ui(create))
        repository.willLoad(transcript: [.a2ui(update)], for: session.id)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then: the stored batch creates no surface, and the one the earlier turn made is gone.
        XCTAssertTrue(sut.blocks.isEmpty)
        XCTAssertNil(sut.surfaceStore.surface(id: "example_surface"))
    }

    func test_a2uiPart_createsTheSurfaceAndShowsItsRow() async throws {
        // Given: a turn whose artifact carries A2UI messages in a data part.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: createSurfaceFrames()))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Show me a gallery"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !viewModel.appliedA2UIBatches.isEmpty }

        // Then: the surface is in the store and the transcript shows its row.
        XCTAssertNotNil(viewModel.surfaceStore.surface(id: "s1"))
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .a2ui(let row) = block else { return false }
            return row.surfaceIDs == ["s1"]
        })
    }

    func test_deletingTheSurface_takesItsRowOutOfTheTranscript() async throws {
        // Given: a turn whose artifact carries A2UI messages that create surface s1.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: createSurfaceFrames()))
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Show me a gallery"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !viewModel.appliedA2UIBatches.isEmpty }
        XCTAssertTrue(viewModel.blocks.contains { block in
            if case .a2ui = block { return true }
            return false
        })

        // When: a batch that deletes the surface arrives.
        viewModel.applyA2UI(KagentA2UIBatch(
            id: "art-del/a2ui/0",
            messages: [Data(#"{"version": "1.0", "deleteSurface": {"surfaceId": "s1"}}"#.utf8)],
            surfaceIDs: [], deletedSurfaceIDs: ["s1"]
        ))

        // Then: the row is gone with the surface.
        XCTAssertFalse(viewModel.blocks.contains { block in
            if case .a2ui = block { return true }
            return false
        })
    }

    // MARK: - Helpers

    private func createSurfaceFrames() -> [String] {
        let task = A2AFixtures.taskID
        let taskStarted = #"{"task": {"id": "\#(task)", "contextId": "ctx-1", "status": {"state": "TASK_STATE_WORKING"}}}"#
        let artifact = #"{"artifactUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "artifact": {"artifactId": "art-a2ui", "#
            + #""name": "Gallery", "parts": [{"data": [{"version": "1.0", "createSurface": {"surfaceId": "s1", "#
            + #""catalogId": "\#(basicCatalogID)"}}], "mediaType": "application/a2ui+json", "#
            + #""metadata": {"mimeType": "application/a2ui+json"}}]}}}"#
        let completed = #"{"statusUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "#
            + #""status": {"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:30:00.000Z"}}}"#
        return [taskStarted, artifact, completed].map(A2AFixtures.result)
    }

    private func makeViewModel() -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: "kagent", supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        let clientRepository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent, session: session, conversation: nil,
            a2aRepository: clientRepository, conversationRepository: conversationsRepository
        )
    }

    private func makeSUT() -> A2ATurnEngine {
        A2ATurnEngine(
            agentID: agent.id, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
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
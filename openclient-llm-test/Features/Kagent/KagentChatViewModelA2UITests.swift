//
//  KagentChatViewModelA2UITests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import A2UICore
import XCTest
@testable import openclient_llm

/// How a kagent chat shows A2UI: the batches a turn or a stored transcript brings are folded
/// into the chat's surfaces, and a surface a batch creates is a row.
@MainActor
final class KagentChatViewModelA2UITests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Dashboards", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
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
        repository = ScriptedKagentRepository()
        repository.willCreate(session: session)
    }

    override func tearDown() async throws {
        repository = nil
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

    // MARK: - Private

    private func makeSUT() -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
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

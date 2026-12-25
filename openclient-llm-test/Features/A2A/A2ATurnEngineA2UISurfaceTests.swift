//
//  A2ATurnEngineA2UISurfaceTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import A2UICore
import Connect
import OrderedJSON
import XCTest
@testable import openclient_llm

/// How a kagent chat keeps the A2UI surfaces of its transcript: a surface is a row where its
/// data part arrived, is changed in place by the batches that follow, leaves when it is deleted,
/// says so when the agent's messages cannot be read, and is rebuilt when the chat attaches to
/// its turn again.
@MainActor
final class A2ATurnEngineA2UISurfaceTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Dashboards", state: .ready, updatedAt: nil,
        failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        repository.willCreate(session: session)
    }

    override func tearDown() async throws {
        repository = nil
        try await super.tearDown()
    }

    // MARK: - Live updates

    func test_updateBatches_changeTheSurfaceInPlace_andLeaveTheRowsAlone() throws {
        // Given: a turn that created a surface, then text.
        let sut = makeSUT()
        sut.apply(.a2ui(create))
        sut.apply(.textReplaced(id: "a", text: "Here it is."))
        let surface = try XCTUnwrap(sut.surfaceStore.surface(id: "orders"))
        let rows = sut.blocks
        let feed = KagentChatFeed.transcriptItems(for: sut.blocks, isTurnActive: true, showsDebugDetails: false)

        // When: the agent streams components and data into it.
        sut.apply(.a2ui(updateComponents(text: "3 orders")))
        sut.apply(.a2ui(updateDataModel))
        sut.apply(.a2ui(updateComponents(text: "4 orders")))

        // Then: the same surface, in the same row, showing what arrived last.
        XCTAssertTrue(sut.surfaceStore.surface(id: "orders") === surface)
        XCTAssertEqual(surface.componentsModel.get("root")?.properties["text"], .string("4 orders"))
        XCTAssertEqual(surface.dataModel.get("/title"), .string("Orders"))
        XCTAssertEqual(sut.blocks, rows)
        XCTAssertEqual(
            KagentChatFeed.transcriptItems(for: sut.blocks, isTurnActive: true, showsDebugDetails: false).map(\.id),
            feed.map(\.id)
        )
    }

    func test_streamedTurn_showsTheSurfaceWhereItsDataPartArrived() async throws {
        // Given: text, the surface, more text.
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"),
            .textReplaced(id: "a", text: "Building it."),
            .a2ui(create), .a2ui(updateComponents(text: "Ready")),
            .textReplaced(id: "b", text: "Done."),
            .finished(.completed)
        ])
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Show my orders"))
        sut.send(.sendTapped)

        // When
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(sut.blocks.map(\.id).dropFirst().count, 3)
        guard case .a2ui(let shown) = sut.blocks[2] else { return XCTFail("Expected an A2UI row, got \(sut.blocks)") }
        XCTAssertEqual(shown.surfaceIDs, ["orders"])
        let surface = try XCTUnwrap(sut.surfaceStore.surface(id: "orders"))
        XCTAssertEqual(surface.componentsModel.get("root")?.properties["text"], .string("Ready"))
    }

    // MARK: - Deletion

    func test_deleteSurface_takesTheSurfaceAndItsRowAway() throws {
        // Given
        let sut = makeSUT()
        sut.apply(.a2ui(create))
        sut.apply(.textReplaced(id: "a", text: "Gone soon."))

        // When
        sut.apply(.a2ui(delete))

        // Then: the rows on either side keep their order.
        XCTAssertNil(sut.surfaceStore.surface(id: "orders"))
        XCTAssertEqual(sut.blocks, [
            .userMessage(id: "u", text: "Show my orders", sentAt: Self.sentAt),
            .agentText(id: "a", text: "Gone soon.", isStreaming: true)
        ])
    }

    func test_mapper_carriesTheSurfacesABatchDeletes() {
        // Given: a part that creates one surface and deletes another.
        var turn = A2ATurnEventMapper.Turn()

        // When
        let events = turn.events(for: KagentTurnFixtures.artifactUpdate([
            KagentTurnFixtures.a2uiPart([
                KagentTurnFixtures.createSurface("fresh"), Self.deleteSurface("stale")
            ])
        ]))

        // Then
        let messages = [
            KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("fresh")),
            KagentTurnFixtures.a2uiJSON(Self.deleteSurface("stale"))
        ]
        XCTAssertEqual(events, [
            .taskStarted(id: KagentTurnFixtures.taskID, contextID: KagentTurnFixtures.sessionID),
            .a2ui(KagentA2UIBatch(
                id: "artifact-1/a2ui/0", messages: messages, surfaceIDs: ["fresh"], deletedSurfaceIDs: ["stale"]
            ))
        ])
    }

    // MARK: - Unreadable payloads

    func test_messagesThatCannotBeRead_showOneNotice_andNoEmptyRow() throws {
        // Given: a batch whose messages name no version this build reads.
        let unreadable = KagentA2UIBatch(
            id: "artifact-1/a2ui/0",
            messages: [KagentTurnFixtures.a2uiJSON(Self.unreadableCreateSurface("broken"))],
            surfaceIDs: ["broken"]
        )
        let sut = makeSUT()
        sut.apply(.a2ui(create))

        // When: it arrives, in a batch with a message that reads.
        let mixed = KagentA2UIBatch(
            id: unreadable.id,
            messages: unreadable.messages + [KagentTurnFixtures.a2uiJSON(Self.deleteSurface("orders"))],
            surfaceIDs: ["broken"],
            deletedSurfaceIDs: ["orders"]
        )
        sut.apply(.a2ui(mixed))

        // Then: a notice where the part arrived, nothing empty, and the rest of the batch applied.
        XCTAssertEqual(sut.blocks.last, .notice(.surfaceUnreadable(id: "artifact-1/a2ui/0/unreadable")))
        XCTAssertEqual(noticeText(sut.blocks.last), Self.expectedNoticeText)
        XCTAssertNil(sut.surfaceStore.surface(id: "broken"))
        XCTAssertNil(sut.surfaceStore.surface(id: "orders"))

        // When: a snapshot delivers the batch again.
        sut.apply(.a2ui(mixed))

        // Then: said once.
        XCTAssertEqual(sut.blocks.count, 2)
    }

    // MARK: - Rebuilding

    func test_updateToASurfaceTheTranscriptNeverMade_saysNothing() {
        // Given: a stored transcript that holds a surface's later update but not what made it.
        let sut = makeSUT()

        // When
        sut.apply(.a2ui(updateComponents(text: "Hello!")))

        // Then: no row and no notice.
        XCTAssertEqual(sut.blocks.map(\.id), ["u"])
    }

    func test_load_rebuildsTheSurfaceFromTheStoredBatches() async throws {
        // Given: a stored turn whose surface was updated and then changed again.
        let stored: [KagentTranscriptEntry] = [
            .message(id: "u", role: .user, text: "Show my orders"),
            .a2ui(create), .a2ui(updateComponents(text: "2 orders")), .a2ui(updateDataModel)
        ]
        repository.willLoad(transcript: stored, for: session.id)
        let sut = makeSUT(session: session)
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }
        let first = try XCTUnwrap(sut.surfaceStore.surface(id: "orders"))

        // When: the transcript is read again.
        sut.loadTranscript()
        await waitUntil { sut.transcript == .loaded && sut.surfaceStore.surface(id: "orders") !== first }

        // Then: the same row, a surface built anew from the same messages.
        XCTAssertEqual(sut.blocks.map(\.id), ["u", create.id])
        let rebuilt = try XCTUnwrap(sut.surfaceStore.surface(id: "orders"))
        XCTAssertEqual(rebuilt.componentsModel.get("root")?.properties["text"], .string("2 orders"))
        XCTAssertEqual(rebuilt.dataModel.get("/title"), .string("Orders"))
        XCTAssertEqual(sut.appliedA2UIBatches.map(\.batch.id), [create.id, "artifact-2/a2ui/0", "artifact-3/a2ui/0"])
    }

    func test_reattach_rebuildsTheSurfacesOfTheTurnsThatStay() throws {
        // Given: an earlier turn made a surface and a later one updated it; the chat attaches
        // to the later turn again, whose first frame drops its reply.
        let sut = makeSUT()
        sut.apply(.a2ui(create))
        sut.apply(.textReplaced(id: "a", text: "Here."))
        sut.blocks.append(.userMessage(id: "u2", text: "Again", sentAt: Self.sentAt))
        sut.apply(.a2ui(updateComponents(text: "Fresh")))
        let stale = try XCTUnwrap(sut.surfaceStore.surface(id: "orders"))
        sut.rebuildsReplyOnFirstEvent = true

        // When
        sut.rebuildReplyIfFirst(.taskStarted(id: "task-9", contextID: "task-9"))

        // Then: the surface of the first turn is back as that turn left it.
        XCTAssertEqual(sut.blocks.map(\.id), ["u", create.id, "a", "u2"])
        XCTAssertEqual(sut.appliedA2UIBatches.map(\.batch.id), [create.id])
        let kept = try XCTUnwrap(sut.surfaceStore.surface(id: "orders"))
        XCTAssertFalse(kept === stale)
        XCTAssertEqual(kept.componentsModel.get("root")?.properties["text"], .string("Hello!"))

        // When: the snapshot delivers the dropped turn's batches again.
        sut.apply(.a2ui(updateComponents(text: "Fresh")))

        // Then
        XCTAssertEqual(kept.componentsModel.get("root")?.properties["text"], .string("Fresh"))
    }

    // MARK: - Feed

    func test_feedItem_ofASurfaceRow_isAMessageBlock() {
        // Given
        let blocks: [KagentChatBlock] = [.a2ui(create)]

        // When
        let items = KagentChatFeed.transcriptItems(for: blocks, isTurnActive: false, showsDebugDetails: false)

        // Then
        XCTAssertEqual(
            items, [.message(id: create.id, .block(.a2ui(create), reasoning: nil), opensWithActivity: false)]
        )
    }

    // MARK: - Private

    private static let sentAt = Date(timeIntervalSince1970: 1_797_363_424)
    private static let expectedNoticeText = String(localized: "The agent sent an interface that could not be shown.")

    private var create: KagentA2UIBatch {
        KagentA2UIBatch(
            id: "artifact-1/a2ui/0",
            messages: [
                KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("orders")),
                KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.updateComponents("orders"))
            ],
            surfaceIDs: ["orders"]
        )
    }

    private func updateComponents(text: String) -> KagentA2UIBatch {
        KagentA2UIBatch(
            id: "artifact-2/a2ui/0",
            messages: [KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.updateComponents("orders", text: text))],
            surfaceIDs: []
        )
    }

    private var updateDataModel: KagentA2UIBatch {
        KagentA2UIBatch(
            id: "artifact-3/a2ui/0",
            messages: [KagentTurnFixtures.a2uiJSON(
                #"{"version": "1.0", "updateDataModel": {"surfaceId": "orders", "value": {"title": "Orders"}}}"#
            )],
            surfaceIDs: []
        )
    }

    private var delete: KagentA2UIBatch {
        KagentA2UIBatch(
            id: "artifact-4/a2ui/0",
            messages: [KagentTurnFixtures.a2uiJSON(Self.deleteSurface("orders"))],
            surfaceIDs: [],
            deletedSurfaceIDs: ["orders"]
        )
    }

    private static func deleteSurface(_ surfaceID: String) -> String {
        #"{"version": "1.0", "deleteSurface": {"surfaceId": "\#(surfaceID)"}}"#
    }

    /// A `createSurface` this build's parser refuses: no version it knows.
    private static func unreadableCreateSurface(_ surfaceID: String) -> String {
        let catalogID = KagentTurnFixtures.basicCatalogID
        return #"{"version": "0.1", "createSurface": {"surfaceId": "\#(surfaceID)", "catalogId": "\#(catalogID)"}}"#
    }

    private func makeSUT(session: KagentSessionSummary? = nil) -> A2ATurnEngine {
        let sut = A2ATurnEngine(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
        if session == nil {
            sut.blocks = [.userMessage(id: "u", text: "Show my orders", sentAt: Self.sentAt)]
        }
        return sut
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

private extension A2ATurnEngineA2UISurfaceTests {
    /// The notice text of a block, for a test to compare with.
    func noticeText(_ block: KagentChatBlock?) -> String? {
        if case .notice(let notice)? = block { return notice.text }
        return nil
    }
}

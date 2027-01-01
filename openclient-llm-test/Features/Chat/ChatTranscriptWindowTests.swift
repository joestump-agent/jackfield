//
//  ChatTranscriptWindowTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatTranscriptWindowTests: XCTestCase {
    private let ids = (0..<500).map(String.init)
    private let screen: CGFloat = 1_000
    /// Where the window scrolled to, as distances from the top.
    private var scrolled: [CGFloat] = []

    override func setUp() async throws {
        try await super.setUp()
        scrolled = []
    }

    // MARK: - Tests — Range

    func test_mountedRange_longChat_isItsNewestItems() {
        let sut = makeSUT()

        XCTAssertEqual(sut.mountedRange(in: ids), 480..<500)
        XCTAssertEqual(sut.reservedSpace, 480 * ChatTranscriptWindow.estimatedHeight)
    }

    func test_mountedRange_shortChat_isAllOfItWithoutReservedSpace() {
        let sut = makeSUT()

        XCTAssertEqual(sut.mountedRange(in: Array(ids.prefix(5))), 0..<5)
        XCTAssertEqual(sut.reservedSpace, 0)
    }

    func test_mountedRange_itemsAdded_keepsTheItemsItHad() {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)
        let placement = sut.placement

        // When / Then
        XCTAssertEqual(sut.mountedRange(in: ids + ["new", "newer"]), 480..<502)
        XCTAssertEqual(sut.placement, placement)
    }

    func test_mountedRange_firstItemGone_staysWhereItWas() {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)

        // Then: edited, so the end of the chat is cut off.
        XCTAssertEqual(sut.mountedRange(in: Array(ids.prefix(300))), 280..<300)
    }

    func test_prepare_newResponseOrOtherChat_startsOver() {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)
        XCTAssertFalse(sut.reveal(.top))
        XCTAssertEqual(sut.mountedRange(in: ids), 0..<20)

        // When / Then
        sut.prepare(for: snapshot(responseRevision: 1))
        XCTAssertEqual(sut.mountedRange(in: ids), 480..<500)

        // When / Then
        sut.prepare(for: snapshot(session: "other", responseRevision: 1))
        XCTAssertEqual(sut.mountedRange(in: ["a", "b"]), 0..<2)
    }

    func test_prepare_streamedText_changesNothing() {
        // Given
        let sut = makeSUT()
        _ = sut.reveal(.top)
        _ = sut.mountedRange(in: ids)
        _ = sut.reveal(.top)

        // When
        sut.prepare(for: .init(
            sessionId: "chat", lastMessageId: "499", responseRevision: 0, streamingRevision: 9, isStreaming: true
        ))

        // Then
        XCTAssertEqual(sut.mountedRange(in: ids), 0..<20)
    }

    // MARK: - Tests — Reveal

    func test_reveal_mountedItem_canBeScrolledToAtOnce() {
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)

        XCTAssertTrue(sut.reveal(.item("490")))
        XCTAssertTrue(sut.reveal(.bottom))
        XCTAssertNil(sut.pendingTarget)
    }

    func test_reveal_itemThatIsNotMounted_mountsWhatSurroundsIt() {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)

        // When
        let isMounted = sut.reveal(.item("250"))

        // Then
        XCTAssertFalse(isMounted)
        XCTAssertEqual(sut.pendingTarget, .item("250"))
        XCTAssertEqual(sut.mountedRange(in: ids), 240..<260)

        // When / Then: from there, the end has to be mounted again.
        XCTAssertFalse(sut.reveal(.bottom))
        XCTAssertEqual(sut.mountedRange(in: ids), 480..<500)
    }

    func test_reveal_unknownItem_isIgnored() {
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)

        XCTAssertTrue(sut.reveal(.item("gone")))
        XCTAssertEqual(sut.mountedRange(in: ids), 480..<500)
    }

    // MARK: - Tests — Growth

    func test_viewport_farFromTheEnds_doesNotGrow() async {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)
        sut.spaceChanged(144_000)

        // When
        sut.viewportChanged(.init(offset: 148_000, height: screen, contentHeight: 152_000))
        await settle()

        // Then
        XCTAssertEqual(sut.range, 480..<500)
    }

    func test_viewport_nearTheFirstItem_growsUpwardAFewAtATime() async {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)
        sut.spaceChanged(144_000)

        // When
        sut.viewportChanged(.init(offset: 145_000, height: screen, contentHeight: 152_000))
        await settle()

        // Then: the rows that were there are not placed anew.
        XCTAssertEqual(sut.range, 480 - ChatTranscriptWindow.growth..<500)
        XCTAssertEqual(sut.reservedSpace, 144_000)
        XCTAssertTrue(scrolled.isEmpty)
    }

    func test_viewport_nearTheLastMountedItem_growsDownward() async {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)
        _ = sut.reveal(.item("250"))
        sut.reachedPendingTarget()
        sut.spaceChanged(72_000)

        // When
        sut.viewportChanged(.init(offset: 76_000, height: screen, contentHeight: 78_000))
        await settle()

        // Then
        XCTAssertEqual(sut.range, 240..<260 + ChatTranscriptWindow.growth)
    }

    func test_reservedSpace_runsOut_isReservedAnewOnlyOnceItIsLetGo() async {
        // Given: 480 more items, but room for hardly any.
        let sut = makeSUT()
        _ = sut.mountedRange(in: ids)
        sut.touchChanged(true)
        sut.spaceChanged(-500)

        // When
        sut.viewportChanged(.init(offset: 4_000, height: screen, contentHeight: 9_000))
        await standStill()

        // Then
        XCTAssertTrue(scrolled.isEmpty)

        // When
        sut.touchChanged(false)
        await standStill()

        // Then: the reader moves by exactly as much as the rows do.
        XCTAssertEqual(scrolled, [4_000 + sut.reservedSpace + 500])
    }

    func test_reservedSpace_leftOverWithEverythingMounted_isTakenAway() async {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: Array(ids.prefix(10)))
        sut.spaceChanged(700)

        // When
        sut.viewportChanged(.init(offset: 2_940, height: screen, contentHeight: 9_000, topInset: 60))
        await standStill()

        // Then
        XCTAssertEqual(sut.reservedSpace, 0)
        XCTAssertEqual(scrolled, [2_300])
    }

    func test_reservedSpace_taken_fromAReaderWhoScrolledIntoIt_endsAtTheFirstItem() async {
        // Given
        let sut = makeSUT()
        _ = sut.mountedRange(in: Array(ids.prefix(10)))
        sut.spaceChanged(700)

        // When
        sut.viewportChanged(.init(offset: 100, height: screen, contentHeight: 9_000, topInset: 60))
        await standStill()

        // Then
        XCTAssertEqual(scrolled, [0])
    }

    func test_reservedSpace_whileTheTextMoves_isLeftAlone() async throws {
        // Given: nothing says whether the scroll goes on, except that the text moves.
        let sut = makeSUT()
        _ = sut.mountedRange(in: Array(ids.prefix(10)))
        sut.spaceChanged(700)

        // When
        for step in 0..<10 {
            sut.viewportChanged(.init(offset: 4_000 - CGFloat(step), height: screen, contentHeight: 9_000))
            try await Task.sleep(for: ChatTranscriptWindow.stillness / 5)
        }

        // Then
        XCTAssertTrue(scrolled.isEmpty)

        // When
        await standStill()

        // Then
        XCTAssertEqual(scrolled, [4_000 - 9 - 700])
    }

    // MARK: - Private

    private func makeSUT() -> ChatTranscriptWindow {
        let sut = ChatTranscriptWindow()
        sut.scrollWithText = { [weak self] in self?.scrolled.append($0) }
        sut.prepare(for: snapshot())
        return sut
    }

    private func snapshot(session: String = "chat", responseRevision: Int = 0) -> ChatScrollState.Snapshot {
        ChatScrollState.Snapshot(sessionId: session, lastMessageId: "499", responseRevision: responseRevision)
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    /// Waits until the text counts as standing still, with time to spare for a busy machine.
    private func standStill() async {
        try? await Task.sleep(for: ChatTranscriptWindow.stillness * 4)
    }
}

//
//  ChatTranscriptScrollTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import XCTest
@testable import openclient_llm

/// Runs the transcript's scroll view in a window and moves it by its offset. That shows which rows are mounted and
/// whether they stay in place; it is no substitute for a finger on a device.
@MainActor
final class ChatTranscriptScrollTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Mounted rows

    func test_open_mountedRows_doNotGrowWithTheChat() throws {
        // When
        let short = try open(messageCount: 60)
        let shortCount = short.log.mounted.count
        window?.isHidden = true
        let long = try open(messageCount: 500)

        // Then
        XCTAssertGreaterThan(shortCount, 0)
        XCTAssertLessThanOrEqual(long.log.mounted.count, 40)
        XCTAssertEqual(long.log.mounted.count, shortCount)
        XCTAssertTrue(long.isOnScreen(499))
        XCTAssertEqual(long.distanceFromBottom, 0, accuracy: 1)
    }

    // MARK: - Tests — Position

    func test_scrollUp_whileAReplyStreams_neverMovesTheText() throws {
        // Given
        let sut = try open(messageCount: 500)
        sut.model.target = sut.id(498)
        spin(0.6)
        let mountedBefore = sut.log.mounted.count

        // When
        var compared = 0
        var largestJump: CGFloat = 0
        for step in 0..<120 {
            let before = sut.rowsOnScreen
            let distance: CGFloat = step % 4 == 3 ? 0 : 120
            sut.scrollView.contentOffset.y -= distance
            if step.isMultiple(of: 2) { sut.live.append([.token("More text that makes the reply taller. ")]) }
            spin()
            for (id, top) in before {
                guard let now = sut.top(of: id) else { continue }
                compared += 1
                largestJump = max(largestJump, abs(now - top - distance))
            }
        }

        // Then
        XCTAssertGreaterThan(compared, 100)
        XCTAssertLessThan(largestJump, 1)
        XCTAssertGreaterThan(sut.log.mounted.count, mountedBefore, "Rows were added above.")
        XCTAssertTrue(sut.log.unmounted.isEmpty, "No row went away.")
    }

    func test_scrollToTheTop_reservedSpaceIsCorrected_withoutMovingTheText() throws {
        // Given: rows much shorter than the space reserved for each.
        let sut = try open(messageCount: 60, content: { "Short \($0)" })
        sut.model.target = sut.id(30)
        spin(0.6)
        let height = sut.scrollView.contentSize.height

        // When: scrolled in steps, with time in between for the space to be corrected.
        var largestJump: CGFloat = 0
        for _ in 0..<60 where !sut.isOnScreen(0) {
            sut.scrollView.contentOffset.y -= 150
            let before = sut.rowsOnScreen
            spin(0.2)
            for (id, top) in before { largestJump = max(largestJump, abs((sut.top(of: id) ?? .infinity) - top)) }
        }

        // Then
        XCTAssertTrue(sut.isOnScreen(0))
        XCTAssertLessThan(largestJump, 1)
        XCTAssertLessThan(sut.scrollView.contentSize.height, height, "The space went away.")
        sut.scrollView.contentOffset.y = -sut.scrollView.adjustedContentInset.top
        spin(0.3)
        let top = try XCTUnwrap(sut.top(of: sut.messages[0].id))
        XCTAssertEqual(top, sut.scrollView.adjustedContentInset.top, accuracy: 8, "No space is left above it.")
    }

    // MARK: - Tests — Targets

    func test_jump_toRowsThatAreNotMounted_showsThem() throws {
        let sut = try open(messageCount: 500)

        for index in [10, 250, 480, 3] {
            // When
            sut.model.target = sut.id(index)
            spin(0.6)

            // Then
            XCTAssertTrue(sut.isOnScreen(index), "\(index)")
            XCTAssertTrue(sut.log.visibleIDs.contains(sut.id(index)), "\(index)")
            XCTAssertNil(sut.model.target)
            XCTAssertLessThanOrEqual(sut.log.mounted.count, 60)
        }
    }

    func test_newResponse_farFromTheBottom_isFollowedAgain() throws {
        // Given
        let sut = try open(messageCount: 500)
        sut.model.target = sut.id(10)
        spin(0.6)
        XCTAssertFalse(sut.isOnScreen(499))

        // When
        sut.model.respond()
        spin(0.4)
        for _ in 0..<10 {
            sut.live.append([.token("Streamed text, long enough to wrap to another line. ")])
            spin()
        }

        // Then
        XCTAssertTrue(sut.isOnScreen(499))
        XCTAssertEqual(sut.distanceFromBottom, 0, accuracy: 1)
    }

    // MARK: - Private

    private func open(
        messageCount: Int,
        content: (Int) -> String = { "Message \($0). " + String(repeating: "Some more words. ", count: $0 % 5 * 12) }
    ) throws -> Harness {
        let messages = (0..<messageCount).map { index in
            ChatMessage(role: index.isMultiple(of: 2) ? .user : .assistant, content: content(index))
        }
        let sut = Harness(messages: messages)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: TranscriptHost(messages: messages, log: sut.log, live: sut.live, model: sut.model)
        )
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        spin(0.4)
        self.window = window
        sut.scrollView = try XCTUnwrap(scrollView(in: window))
        return sut
    }

    private func scrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView, scrollView.bounds.height > 300 { return scrollView }
        return view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
    }

    private func spin(_ seconds: Double = 0.02) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}

// MARK: - Harness

@MainActor
private final class Harness {
    let messages: [ChatMessage]
    let log = RowLog()
    let live = ChatLiveReply()
    let model: TranscriptModel
    var scrollView = UIScrollView()

    init(messages: [ChatMessage]) {
        self.messages = messages
        model = TranscriptModel(lastID: messages.last?.id.uuidString)
        live.settle(itemID: messages.last?.id.uuidString, text: .init(content: "Start"))
    }

    /// The distance of each row on screen from the window's top.
    var rowsOnScreen: [UUID: CGFloat] {
        log.markers.keys.reduce(into: [:]) { rows, id in
            guard let top = top(of: id), top > 0, top < scrollView.bounds.height else { return }
            rows[id] = top
        }
    }

    /// Read from the views themselves, because SwiftUI can report a row's place before the scroll view has moved.
    func top(of id: UUID) -> CGFloat? {
        guard let marker = log.markers[id]?.view, marker.window != nil else { return nil }
        return marker.convert(marker.bounds, to: nil).minY
    }

    var distanceFromBottom: CGFloat {
        scrollView.contentSize.height + scrollView.adjustedContentInset.bottom
            - scrollView.bounds.height - scrollView.contentOffset.y
    }

    func id(_ index: Int) -> String { messages[index].id.uuidString }

    func isOnScreen(_ index: Int) -> Bool {
        log.mounted.contains(messages[index].id) && log.visibleIDs.contains(id(index))
    }
}

@MainActor
private final class RowLog {
    var mounted: Set<UUID> = []
    var unmounted: Set<UUID> = []
    var markers: [UUID: Marker] = [:]
    var visibleIDs: [String] = []
}

@MainActor @Observable
private final class TranscriptModel {
    var target: String?
    private(set) var responseRevision = 0
    private let lastID: String?

    init(lastID: String?) {
        self.lastID = lastID
    }

    var snapshot: ChatScrollState.Snapshot {
        .init(sessionId: "chat", lastMessageId: lastID, responseRevision: responseRevision, isStreaming: true)
    }

    func respond() { responseRevision += 1 }
}

private struct TranscriptHost: View {
    let messages: [ChatMessage]
    let log: RowLog
    let live: ChatLiveReply
    @Bindable var model: TranscriptModel
    private let noDate: ([ChatMessage], [String]) -> Date? = { _, _ in nil }

    var body: some View {
        ChatTranscriptScrollView(
            value: messages,
            snapshot: model.snapshot,
            scrollToItemID: $model.target,
            liveReply: live,
            visibleDate: noDate
        ) { messages in
            let items: [ChatTranscriptItem<ChatMessage>] = messages.map {
                .message(id: $0.id.uuidString, $0, opensWithActivity: false)
            }
            ChatTranscriptList(items: items) { _, message in
                TranscriptRow(message: message, live: message.id == messages.last?.id ? live : nil, log: log)
            }
            .chatTranscriptColumn()
        }
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.01) { log.visibleIDs = $0 }
    }
}

private struct TranscriptRow: View {
    let message: ChatMessage
    let live: ChatLiveReply?
    let log: RowLog

    var body: some View {
        MessageBubbleView(message: live.map { message.showing($0.snapshot) } ?? message, isStreaming: live != nil)
            .onAppear { log.mounted.insert(message.id) }
            .onDisappear {
                log.mounted.remove(message.id)
                log.unmounted.insert(message.id)
            }
            .background { RowMarker(id: message.id, log: log) }
    }
}

private struct Marker {
    weak var view: UIView?
}

private struct RowMarker: UIViewRepresentable {
    let id: UUID
    let log: RowLog

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        log.markers[id] = Marker(view: view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

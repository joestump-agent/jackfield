//
//  ChatTranscriptWindow.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The part of a transcript that is mounted. A chat opens on its newest items, and the window grows as the reader
/// nears one of its ends, so what opening costs depends on the screen rather than on the length of the chat.
///
/// The mounted rows sit in a `ChatTranscriptStack` with their real heights. A lazy stack guesses the height of the rows
/// it has not built, which moves the text whenever a guess is corrected, makes a jump to such a row miss it, and
/// forgets what the reader opened in a row that left the screen. Here a guess is corrected only while the text stands
/// still, and no row is taken away while someone reads.
@Observable
final class ChatTranscriptWindow {
    // MARK: - Types

    enum Target: Equatable {
        case item(String)
        case top
        case bottom
    }

    /// What of the transcript is on screen, in the coordinates of the scrolled content.
    struct Viewport: Equatable {
        var offset: CGFloat = 0
        var height: CGFloat = 0
        var contentHeight: CGFloat = 0
        /// How far the content's top edge can be from the scroll view's, which bars above it cover.
        var topInset: CGFloat = 0
    }

    // MARK: - Properties

    /// How many items a chat opens with. Collapsed tool calls, the shortest rows, still fill a phone's screen.
    static let initialCount = 20
    /// How many items are added at a time, few enough not to interrupt a scroll.
    static let growth = 4
    /// The window grows while fewer than this many screens are left to scroll towards one of its ends.
    static let reach: CGFloat = 2
    /// The space reserved for an item that is not mounted.
    static let estimatedHeight: CGFloat = 300
    /// For how long the text must not have moved to count as standing still.
    static let stillness: Duration = .milliseconds(100)

    /// Where to scroll once the items around it are mounted.
    private(set) var pendingTarget: Target?
    /// Read by whoever draws the window, to be drawn again when it changes. The rest is settled while drawing.
    private var revision = 0

    /// The mounted items, as positions in `ids`.
    @ObservationIgnored private(set) var range = 0..<0
    /// Names the last time the rows were put in place anew, rather than added to.
    @ObservationIgnored private(set) var placement = 0
    /// The space above the first item as of that placement.
    @ObservationIgnored private(set) var reservedSpace: CGFloat = 0
    @ObservationIgnored private var ids: [String] = []
    /// The first mounted item, `nil` until the window was placed.
    @ObservationIgnored private var firstID: String?
    /// The last mounted item, `nil` when the window reaches the end and takes in what is added there.
    @ObservationIgnored private var lastID: String?
    @ObservationIgnored private var sessionID: String?
    @ObservationIgnored private var responseRevision: Int?
    /// The space above the first item right now. Items added above use it up.
    @ObservationIgnored private var space: CGFloat = 0
    @ObservationIgnored private var viewport = Viewport()
    @ObservationIgnored private var isTouched = false
    @ObservationIgnored private var isAdjusting = false
    /// Scrolls to where the reader's text goes when the space above the first item is reserved anew, as a distance from
    /// where a scroll to the top ends. It is called in the update that moves the rows, so no frame shows one alone.
    @ObservationIgnored var scrollWithText: ((CGFloat) -> Void)?

    // MARK: - Drawing

    /// Starts over at the newest items for another chat or a new response, which are both followed from the bottom.
    /// Called while drawing, so that a long chat is never drawn through the window of the one before it.
    func prepare(for snapshot: ChatScrollState.Snapshot) {
        guard sessionID != snapshot.sessionId || responseRevision != snapshot.responseRevision else { return }
        sessionID = snapshot.sessionId
        responseRevision = snapshot.responseRevision
        firstID = nil
        lastID = nil
    }

    /// The items to mount out of all there are.
    func mountedRange(in ids: [String]) -> Range<Int> {
        _ = revision
        self.ids = ids
        let newest = max(0, ids.count - Self.initialCount)
        var first = newest
        if let firstID {
            // An item that is gone leaves the window where it was, as far as there still are items.
            first = ids.firstIndex(of: firstID) ?? min(range.lowerBound, newest)
        } else {
            reserve(CGFloat(first) * Self.estimatedHeight)
        }
        var end = ids.count
        if let lastID, let last = ids.lastIndex(of: lastID), last >= first {
            end = last + 1
        } else {
            lastID = nil
        }
        firstID = first < ids.count ? ids[first] : nil
        range = first..<end
        return range
    }

    // MARK: - Following the reader

    func viewportChanged(_ viewport: Viewport) {
        self.viewport = viewport
        adjustIfNeeded()
    }

    func spaceChanged(_ space: CGFloat) {
        self.space = space
        adjustIfNeeded()
    }

    /// Whether someone holds the text. That it scrolls is told by its offset instead: the scroll view does not always
    /// report the end of an animated scroll, as when the text was already where the animation was to take it.
    func touchChanged(_ isTouched: Bool) {
        self.isTouched = isTouched
        adjustIfNeeded()
    }

    // MARK: - Scrolling

    /// Mounts what `target` needs. `true` when it already is, so that it can be scrolled to at once; otherwise it
    /// becomes the pending target. An item the transcript does not have is ignored.
    func reveal(_ target: Target) -> Bool {
        let first: Int
        switch target {
        case .bottom:
            guard range.upperBound < ids.count else { return true }
            first = max(0, ids.count - Self.initialCount)
        case .top:
            guard range.lowerBound > 0 else { return true }
            first = 0
        case .item(let id):
            guard let index = ids.firstIndex(of: id), !range.contains(index) else { return true }
            first = max(0, index - Self.initialCount / 2)
        }
        place(first..<first + Self.initialCount)
        reserve(CGFloat(range.lowerBound) * Self.estimatedHeight)
        pendingTarget = target
        return false
    }

    func reachedPendingTarget() {
        pendingTarget = nil
    }

    // MARK: - Private

    private enum Adjustment {
        case growUpward, growDownward
        case reserve(CGFloat)
        case reveal(Int)

        /// Whether it moves the scroll view, which has to wait until a scroll arrived wherever it is going.
        var needsStillness: Bool {
            switch self {
            case .growUpward, .growDownward: false
            case .reserve, .reveal: true
            }
        }
    }

    private var neededAdjustment: Adjustment? {
        guard viewport.height > 0, !ids.isEmpty, pendingTarget == nil else { return nil }
        let reach = viewport.height * Self.reach
        let hiddenAbove = range.lowerBound
        if hiddenAbove > 0, viewport.offset + viewport.height < space - reach {
            // Far beyond what is mounted, as after a tap on the status bar or a drag of the scroll bar.
            return .reveal(Int(max(0, viewport.offset) / space * CGFloat(hiddenAbove)))
        }
        if hiddenAbove > 0, viewport.offset - space < reach { return .growUpward }
        if range.upperBound < ids.count, viewport.contentHeight - viewport.offset - viewport.height < reach {
            return .growDownward
        }
        guard !isTouched else { return nil }
        if hiddenAbove == 0 { return abs(space) < 1 ? nil : .reserve(0) }
        return space < reach ? .reserve(CGFloat(hiddenAbove) * Self.estimatedHeight + reach) : nil
    }

    /// Makes one adjustment per pass of the run loop, so that each is laid out before the next is considered.
    private func adjustIfNeeded() {
        guard !isAdjusting, neededAdjustment != nil else { return }
        isAdjusting = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            if neededAdjustment?.needsStillness == true, await !standsStill() {
                isAdjusting = false
                return adjustIfNeeded()
            }
            isAdjusting = false
            guard let adjustment = neededAdjustment else { return }
            switch adjustment {
            case .growUpward:
                place(range.lowerBound - Self.growth..<range.upperBound)
            case .growDownward:
                place(range.lowerBound..<range.upperBound + Self.growth)
            case .reserve(let newSpace):
                // Whoever scrolled into the space that goes away ends up at the first item.
                let distance = max(0, viewport.offset + viewport.topInset + newSpace - space)
                reserve(newSpace)
                revision += 1
                scrollWithText?(distance)
            case .reveal(let index):
                _ = reveal(index == 0 ? .top : .item(ids[index]))
            }
        }
    }

    /// Looks several times: after the main thread was busy, a single look could come before the scroll view told where
    /// it is by now.
    private func standsStill() async -> Bool {
        let offset = viewport.offset
        for _ in 0..<5 {
            try? await Task.sleep(for: Self.stillness / 5)
            guard viewport.offset == offset else { return false }
        }
        return true
    }

    private func reserve(_ newSpace: CGFloat) {
        placement += 1
        reservedSpace = newSpace
    }

    private func place(_ newRange: Range<Int>) {
        range = newRange.clamped(to: 0..<ids.count)
        firstID = range.isEmpty ? nil : ids[range.lowerBound]
        lastID = range.upperBound < ids.count && !range.isEmpty ? ids[range.upperBound - 1] : nil
        revision += 1
    }
}

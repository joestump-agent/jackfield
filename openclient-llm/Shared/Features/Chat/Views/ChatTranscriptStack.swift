//
//  ChatTranscriptStack.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// A vertical stack that rows can be added on top of without moving the ones it has. It keeps `reservedSpace` free
/// above its first row and lays older rows out into it, so whoever reads further down sees nothing move and the scroll
/// view has nothing to correct, not even in the middle of a scroll.
///
/// The space is a guess of how tall the missing rows are. When it runs out, rows go above the stack's top edge until
/// the space is reserved anew, which `placement` tells: a new one puts the first row at `reservedSpace` again.
nonisolated struct ChatTranscriptStack: Layout {
    // MARK: - Types

    struct Cache {
        var placement: Int?
        /// The row that stays where it is, and its distance from the top.
        var heldID: String?
        var heldY: CGFloat = 0
    }

    // MARK: - Properties

    let placement: Int
    let reservedSpace: CGFloat

    // MARK: - Layout

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let sizes = sizes(of: subviews, proposal: proposal)
        let top = top(of: subviews, heights: sizes.map(\.height), cache: cache)
        let width = proposal.width ?? sizes.map(\.width).max() ?? 0
        return CGSize(width: width, height: max(0, top + sizes.reduce(0) { $0 + $1.height }))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let proposal = ProposedViewSize(width: bounds.width, height: nil)
        let sizes = sizes(of: subviews, proposal: proposal)
        let top = top(of: subviews, heights: sizes.map(\.height), cache: cache)
        var rowTop = bounds.minY + top
        for (subview, size) in zip(subviews, sizes) {
            subview.place(at: CGPoint(x: bounds.midX, y: rowTop), anchor: .top, proposal: proposal)
            rowTop += size.height
        }
        cache = Cache(placement: placement, heldID: subviews.first?[ChatTranscriptRowID.self], heldY: top)
    }

    // MARK: - Private

    private func sizes(of subviews: Subviews, proposal: ProposedViewSize) -> [CGSize] {
        let proposal = ProposedViewSize(width: proposal.width, height: nil)
        return subviews.map { $0.sizeThatFits(proposal) }
    }

    /// Where the first row goes: as far above the row that is held in place as the rows between them are tall.
    private func top(of subviews: Subviews, heights: [CGFloat], cache: Cache) -> CGFloat {
        guard cache.placement == placement, let heldID = cache.heldID else { return reservedSpace }
        guard let index = subviews.firstIndex(where: { $0[ChatTranscriptRowID.self] == heldID }) else {
            return cache.heldY
        }
        return cache.heldY - heights[..<index].reduce(0, +)
    }
}

/// The transcript item a row of a `ChatTranscriptStack` shows.
nonisolated struct ChatTranscriptRowID: LayoutValueKey {
    static let defaultValue: String? = nil
}

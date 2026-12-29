//
//  ChatTranscriptLayout.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The geometry every chat transcript shares, whichever chat provider wrote it.
enum ChatTranscriptLayout {
    /// The widest prose and the composer grow, so lines stay readable in wide windows.
    static let maxContentWidth: CGFloat = 800
    /// The leading inset of the rows around an assistant's text: thinking, round cards, and notices. An assistant has
    /// no avatar, so they share the leading edge of its text, which is the transcript column's own.
    static let activityInset: CGFloat = 0
    /// The gap between unrelated items, such as two messages.
    static let messageSpacing: CGFloat = 16

    /// The gap above an item. Adjacent activity rows (thinking chips and tool calls) keep the in-card row spacing, so a
    /// run reads as one feed across round cards and into a reply that opens with its thinking; every other pair is a
    /// message apart. `previousEndsWithActivity` is `nil` for the first item, which has no gap.
    static func spacing(previousEndsWithActivity: Bool?, startsWithActivity: Bool) -> CGFloat {
        guard let previousEndsWithActivity else { return 0 }
        return previousEndsWithActivity && startsWithActivity ? AgentActivityLayout.rowSpacing : messageSpacing
    }
}

extension View {
    /// Lays the transcript out across the available width. Individual prose and composer content keep their readable
    /// measure, while activity rows and assistant response rows can use the full window.
    func chatTranscriptColumn() -> some View {
        padding(.horizontal, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
    }
}

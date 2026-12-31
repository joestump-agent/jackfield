//
//  ChatTranscriptView.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// The transcript of the chat on screen, as a view of its own: a new message draws it again without the chat's toolbar,
/// menus, sheets and composer, and a change to one of those leaves it alone.
struct ChatTranscriptView<Session: ChatSession>: View {
    // MARK: - Properties

    let session: Session
    @Binding var scrollToItemID: String?
    /// Bumped when the pinned checklist changes height, so a followed bottom stays in view.
    let todoPanelRevision: Int
    let onCustomizationSettingsTapped: (() -> Void)?

    // MARK: - View

    var body: some View {
        ChatTranscriptScrollView(
            value: session.transcriptValue,
            snapshot: session.scrollSnapshot,
            scrollToItemID: $scrollToItemID,
            liveReply: session.liveReply,
            renderedRevision: session.renderedMessageRevision + todoPanelRevision,
            visibleDate: { value, visibleIDs in session.visibleDate(in: value, visibleIDs: visibleIDs) },
            freeze: { session.frozenTranscript($0) },
            refreshFrozen: { frozen, live in session.refreshFrozenTranscript(frozen: frozen, live: live) },
            content: { value in
                session.transcriptContent(
                    value,
                    onCustomizationSettingsTapped: onCustomizationSettingsTapped
                )
            }
        )
    }
}

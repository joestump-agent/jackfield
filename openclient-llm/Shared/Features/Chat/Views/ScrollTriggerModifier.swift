//
//  ScrollTriggerModifier.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

enum ChatScrollAnchor: Hashable {
    case top
    case bottom
}

struct ScrollTriggerModifier: ViewModifier {
    @Binding var scrollToMessageId: String?
    @Binding var scrollState: ChatScrollState

    let proxy: ScrollViewProxy
    let window: ChatTranscriptWindow
    let snapshot: ChatScrollState.Snapshot
    /// Read here rather than by the scroll view, so that streamed text scrolls it without drawing it again.
    let liveReply: ChatLiveReply?
    let renderedMessageRevision: Int

    func body(content: Content) -> some View {
        content
            .onChange(of: snapshot, initial: true) { previousSnapshot, snapshot in
                let isInitial = previousSnapshot == snapshot
                let startsResponse = previousSnapshot.sessionId != snapshot.sessionId
                    || previousSnapshot.responseRevision != snapshot.responseRevision
                if !isInitial, !startsResponse, !scrollState.isFollowingBottom { return }
                guard scrollState.update(from: isInitial ? nil : previousSnapshot, to: snapshot) else { return }
                scrollToBottom()
            }
            .onChange(of: liveReply?.revision) {
                guard scrollState.isFollowingBottom else { return }
                scrollToBottom()
            }
            .onChange(of: renderedMessageRevision) {
                guard scrollState.isFollowingBottom else { return }
                scrollToBottom()
            }
            .onChange(of: scrollToMessageId) { _, newId in
                guard let id = newId else { return }
                scrollState.detach()
                scrollToMessageId = nil
                guard window.reveal(.item(id)) else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(id)
                }
            }
            .onChange(of: window.pendingTarget) { _, target in
                guard let target else { return }
                window.reachedPendingTarget()
                scroll(to: target)
            }
            .modifier(ChatTranscriptWindowModifier(window: window, followBottom: {
                guard scrollState.isFollowingBottom else { return false }
                scrollToBottom()
                return true
            }))
    }

    private func scrollToBottom() {
        guard window.reveal(.bottom) else { return }
        scroll(to: .bottom)
    }

    /// Goes to a mounted place at once. There is nothing to animate over on the way to one that was not mounted.
    private func scroll(to target: ChatTranscriptWindow.Target) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            switch target {
            case .item(let id): proxy.scrollTo(id, anchor: .center)
            case .top: proxy.scrollTo(ChatScrollAnchor.top, anchor: .top)
            case .bottom: proxy.scrollTo(ChatScrollAnchor.bottom, anchor: .bottom)
            }
        }
    }
}

// MARK: - ChatTranscriptWindowModifier

/// Tells the window what is on screen, and keeps the reader in place when the space above its first item is reserved
/// anew, which it does only while nothing scrolls.
private struct ChatTranscriptWindowModifier: ViewModifier {
    let window: ChatTranscriptWindow
    /// Scrolls to the bottom when that is what the transcript follows, and tells whether it is.
    let followBottom: () -> Bool
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: ChatTranscriptWindow.Viewport.self) { geometry in
                ChatTranscriptWindow.Viewport(
                    offset: geometry.contentOffset.y,
                    height: geometry.containerSize.height,
                    contentHeight: geometry.contentSize.height,
                    topInset: geometry.contentInsets.top
                )
            } action: { old, viewport in
                if old.contentHeight != viewport.contentHeight, let offset = window.takeCorrectedOffset(),
                   !followBottom() {
                    position.scrollTo(y: offset)
                }
                window.viewportChanged(viewport)
            }
    }
}

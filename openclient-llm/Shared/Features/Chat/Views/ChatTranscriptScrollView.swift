//
//  ChatTranscriptScrollView.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The scroll view every chat transcript sits in, whichever chat provider wrote it. It follows the bottom as the
/// transcript grows, lets go when the reader scrolls, offers the way back to either end, and shows the date of what
/// is in view while the reader scrolls. Automatic positioning is driven by `snapshot` and `liveReply`, never by
/// geometry.
///
/// While the reader scrolls during a reply, the transcript keeps showing the `value` it had when the scroll began, so
/// streamed layout does not move under their finger: `freeze` has it hold the live reply too, and `refreshFrozen`
/// carries over what may change meanwhile.
struct ChatTranscriptScrollView<Value: Equatable, Content: View>: View {
    // MARK: - Properties

    let value: Value
    let snapshot: ChatScrollState.Snapshot
    /// An item to bring into view, such as a search result. The view clears it once it scrolled there.
    @Binding var scrollToItemID: String?
    /// The reply streaming into the transcript, for the providers that keep it apart from `value`.
    var liveReply: ChatLiveReply?
    /// Bumped when a row's rendered layout changed after it arrived, so a followed bottom stays in view.
    var renderedRevision = 0
    /// The date of the first of the items in view, given their ids, for the date shown while the reader scrolls.
    let visibleDate: (_ value: Value, _ visibleIDs: [String]) -> Date?
    var freeze: (_ value: Value) -> Value = { $0 }
    var refreshFrozen: (_ frozen: Value, _ live: Value) -> Value = { frozen, _ in frozen }
    @ViewBuilder let content: (Value) -> Content

    @State private var scrollState = ChatScrollState()
    @State private var frozenValue: Value?
    @State private var window = ChatTranscriptWindow()

    // MARK: - View

    var body: some View {
        let presented = presentedValue
        window.prepare(for: snapshot)
        let showsButtons = !scrollState.isFollowingBottom && !scrollState.isUserScrolling
            && snapshot.lastMessageId != nil
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: 1)
                        .id(ChatScrollAnchor.top)
                    content(presented)
                    Color.clear
                        .frame(height: 1)
                        .id(ChatScrollAnchor.bottom)
                }
            }
            .environment(window)
#if os(iOS)
            .scrollDismissesKeyboard(.interactively)
#elseif os(macOS)
            .contentMargins(.top, 16, for: .scrollContent)
#endif
            .onScrollPhaseChange { _, newPhase in
                handleScrollPhaseChange(newPhase)
                window.touchChanged(newPhase == .tracking || newPhase == .interacting)
            }
            .modifier(ScrollTriggerModifier(
                scrollToMessageId: $scrollToItemID,
                scrollState: $scrollState,
                proxy: proxy,
                window: window,
                snapshot: snapshot,
                liveReply: liveReply,
                renderedMessageRevision: renderedRevision
            ))
            .modifier(ChatScrollDateModifier(
                isUserScrolling: scrollState.isUserScrolling,
                visibleDate: { visibleDate(presented, $0) }
            ))
            .overlay(alignment: .topTrailing) {
                if showsButtons {
                    ChatScrollAnchorButton(isTop: true) {
                        scrollState.detach()
                        guard window.reveal(.top) else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(ChatScrollAnchor.top, anchor: .top)
                        }
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if showsButtons {
                    ChatScrollAnchorButton(isTop: false) {
                        scrollState.followBottom()
                        guard window.reveal(.bottom) else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(ChatScrollAnchor.bottom, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .onChange(of: snapshot.sessionId) {
            clearFrozenValue()
        }
        .onChange(of: snapshot.responseRevision) {
            clearFrozenValue()
        }
    }
}

// MARK: - Private

private extension ChatTranscriptScrollView {
    var presentedValue: Value {
        guard scrollState.isUserScrolling, let frozenValue else { return value }
        return refreshFrozen(frozenValue, value)
    }

    func handleScrollPhaseChange(_ phase: ScrollPhase) {
        if phase == .interacting {
            if !scrollState.isUserScrolling {
                frozenValue = snapshot.isStreaming ? freeze(value) : nil
            }
            scrollState.userScrollBegan()
        } else if phase == .idle, scrollState.isUserScrolling {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                scrollState.userScrollEnded()
                frozenValue = nil
            }
        }
    }

    func clearFrozenValue() {
        guard frozenValue != nil else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            frozenValue = nil
        }
    }
}

// MARK: - ChatScrollAnchorButton

/// The way to the top or back to the latest content, shown once the reader scrolled away from the bottom.
private struct ChatScrollAnchorButton: View {
    let isTop: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isTop ? "chevron.up" : "chevron.down")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .glassEffect(.regular, in: .circle)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isTop
            ? String(localized: "Scroll to top")
            : String(localized: "Scroll to bottom"))
        .padding(.trailing, 16)
        .padding(isTop ? .top : .bottom, 16)
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}

// MARK: - ChatScrollDateModifier

private struct ChatScrollDateModifier: ViewModifier {
    let isUserScrolling: Bool
    let visibleDate: ([String]) -> Date?

    @State private var visibleItemIDs: [String] = []

    func body(content: Content) -> some View {
        content
            .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.01) {
                visibleItemIDs = $0
            }
            .overlay(alignment: .top) {
                if isUserScrolling, let date = visibleDate(visibleItemIDs) {
                    floatingDateLabel(date)
                        .padding(.top, 16)
                        .allowsHitTesting(false)
                }
            }
    }
}

private extension ChatScrollDateModifier {
    func floatingDateLabel(_ date: Date) -> some View {
        Text(floatingDateText(date))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
    }

    func floatingDateText(_ date: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDateInToday(date) {
            return String(localized: "Today")
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: Date()) {
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return date.formatted(.dateTime.day().month(.wide).year())
    }
}

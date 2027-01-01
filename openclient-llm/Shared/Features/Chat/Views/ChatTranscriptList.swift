//
//  ChatTranscriptList.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The rows of a chat transcript that its `ChatTranscriptWindow` mounts, spaced as one feed. Round cards, thinking, and
/// notices are drawn here; messages are drawn by `messageRow`, because which message actions a chat offers depends on
/// its provider.
struct ChatTranscriptList<Message: Equatable, MessageRow: View>: View {
    // MARK: - Properties

    let items: [ChatTranscriptItem<Message>]
    /// The reply streaming into the transcript, for a provider whose live row can be thinking on its own.
    var liveReply: ChatLiveReply?
    @ViewBuilder let messageRow: (_ id: String, _ message: Message) -> MessageRow
    @Environment(ChatTranscriptWindow.self) private var window

    private static var stackSpace: String { "transcript" }

    // MARK: - View

    var body: some View {
        let gaps = ChatTranscriptItem.spacing(for: items)
        let range = window.mountedRange(in: items.map(\.id))
        // Each item sets its own top spacing, so adjacent activity rows stay 8 pt apart.
        ChatTranscriptStack(placement: window.placement, reservedSpace: window.reservedSpace) {
            ForEach(Array(items.enumerated())[range], id: \.element.id) { index, item in
                row(item)
                    .padding(.top, gaps[index])
                    .id(item.id)
                    .transition(.opacity)
                    .onGeometryChange(for: CGFloat?.self) { proxy in
                        index == range.lowerBound ? proxy.frame(in: .named(Self.stackSpace)).minY : nil
                    } action: { space in
                        if let space { window.spaceChanged(space) }
                    }
                    // Last, because the modifiers above do not pass it on.
                    .layoutValue(key: ChatTranscriptRowID.self, value: item.id)
            }
        }
        .coordinateSpace(.named(Self.stackSpace))
        .scrollTargetLayout()
    }

    // MARK: - Private

    @ViewBuilder
    private func row(_ item: ChatTranscriptItem<Message>) -> some View {
        switch item {
        case .message(let id, let message, _):
            messageRow(id, message)
        case .round(_, let state):
            AgentRoundCardView(state: state)
        case .thinking(let id, let text, let isActive):
            ChatTranscriptThinkingRow(
                itemID: id, reasoning: text, isActive: isActive, liveReply: isActive ? liveReply : nil
            )
        case .notice(_, let text, let symbolName):
            Label(text, systemImage: symbolName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, ChatTranscriptLayout.activityInset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - ChatTranscriptThinkingRow

/// The Thinking chip for thinking that stands on its own, aligned with the round cards and the assistant's text.
private struct ChatTranscriptThinkingRow: View {
    // MARK: - Properties

    let itemID: String
    let reasoning: String
    let isActive: Bool
    /// Read here, so streamed thinking draws this row again and no other.
    let liveReply: ChatLiveReply?
    @State private var isExpanded = false

    // MARK: - View

    var body: some View {
        let live = liveReply.flatMap { $0.itemID == itemID ? $0.text.content : nil }
        AgentThinkingRowView(reasoning: live ?? reasoning, isActive: isActive, isExpanded: $isExpanded)
            .padding(.leading, ChatTranscriptLayout.activityInset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

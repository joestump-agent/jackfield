//
//  ChatTodoPanelView.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// The agent's checklist, pinned above the composer. Collapsed it is one row with the current task and the progress;
/// expanded it lists every task, scrolling once the list outgrows its share of the screen.
struct ChatTodoPanelView: View {
    // MARK: - Properties

    let list: ChatTodoList
    /// Whether a response is under way, which is when the current task is being worked on.
    let isActive: Bool
    @Binding var isExpanded: Bool
    /// Called once the panel has its new height after it expanded or collapsed.
    var onHeightSettled: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
#if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
#endif

    // MARK: - View

    var body: some View {
        VStack(spacing: 0) {
            header
            if isExpanded {
                checklist
                    .transition(.opacity)
            }
        }
        .clipped()
        .chatComposerSurface()
    }
}

// MARK: - Private

private extension ChatTodoPanelView {
    var header: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                isExpanded.toggle()
            } completion: {
                onHeightSettled()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: list.isComplete ? "checkmark.circle.fill" : "checklist")
                    .foregroundStyle(Color.appAccent)
                    .symbolEffect(
                        .pulse,
                        options: .repeat(.continuous),
                        isActive: isActive && !list.isComplete && !reduceMotion
                    )
                Text(title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: "\(list.completedCount)/\(list.items.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.up")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
            .font(.caption)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            // The row is as low as the chips, but stays 44 pt tall to the touch.
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Tasks"))
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(isExpanded
            ? String(localized: "Hides the task list.")
            : String(localized: "Shows the task list."))
    }

    var checklist: some View {
        ChatTodoHeightLimit(maximum: maximumChecklistHeight) {
            ViewThatFits(in: .vertical) {
                checklistRows
                ScrollViewReader { proxy in
                    ScrollView {
                        checklistRows
                    }
                    .onAppear { scrollToCurrentItem(proxy) }
                    .onChange(of: list.currentIndex) { scrollToCurrentItem(proxy) }
                }
            }
        }
    }

    var checklistRows: some View {
        AgentTodosChecklistView(items: list.items)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
    }

    /// The row names the current task while collapsed. Expanded, the list below already does.
    var title: String {
        if isExpanded { return String(localized: "Tasks") }
        return list.currentItem?.content ?? String(localized: "All tasks complete")
    }

    var accessibilityValue: String {
        let progress = String(localized: "\(list.completedCount) of \(list.items.count) complete")
        let state = isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed")
        return [progress, list.currentItem?.content, state].compactMap(\.self).joined(separator: ", ")
    }

    /// Keeps the transcript and the composer in view, also with little height, such as an iPhone in landscape.
    var maximumChecklistHeight: CGFloat {
#if os(iOS)
        verticalSizeClass == .compact ? 96 : 220
#else
        220
#endif
    }

    func scrollToCurrentItem(_ proxy: ScrollViewProxy) {
        guard let index = list.currentIndex else { return }
        proxy.scrollTo(index, anchor: .center)
    }
}

// MARK: - ChatTodoHeightLimit

/// Gives its content the height it wants up to a maximum. A frame with a maximum height would take all of it, also for
/// a list of two tasks.
private struct ChatTodoHeightLimit: Layout {
    let maximum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, maximum))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: - Previews

#Preview("Todo panel") {
    @Previewable @State var collapsed = false
    @Previewable @State var expanded = true
    let list = ChatTodoList(items: [
        TodoChecklistItem(content: "Draft the outline", status: .completed),
        TodoChecklistItem(content: "Write the introduction", status: .inProgress),
        TodoChecklistItem(content: "Proofread the final draft", status: .pending)
    ])
    VStack {
        ChatTodoPanelView(list: list, isActive: true, isExpanded: $collapsed)
        ChatTodoPanelView(list: list, isActive: false, isExpanded: $expanded)
    }
    .frame(width: 390)
}

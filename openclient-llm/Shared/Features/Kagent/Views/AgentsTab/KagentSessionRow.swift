//
//  KagentSessionRow.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// One chat in an agent's chat list, drawn like a row of the Chats history: the icon, the title,
/// the time it was last updated, and a mark when the agent is still working in the chat or is
/// waiting there for an answer. kagent stores no message on a session, so there is no preview.
struct KagentSessionRow: View {
    // MARK: - Properties

    let session: KagentSessionSummary
    /// The unfinished task the session holds, or `nil` when none is known to.
    var activity: KagentActiveSession?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // MARK: - View

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                metadata
            }
            .multilineTextAlignment(.leading)
            if let mark = session.activityMark(for: activity) {
                activityMark(mark)
                    .padding(.top, 3)
            }
        }
        .padding(.horizontal, 12)
#if os(macOS)
        .padding(.vertical, 6)
#else
        .padding(.vertical, 8)
#endif
        .contentShape(RoundedRectangle(cornerRadius: 14))
        // The row is a button's label: read as one, so the state comes with the title and the time.
        .accessibilityElement(children: .combine)
    }

    // MARK: - Date

    /// How the row dates a session, as the Chats history dates a conversation: the time today,
    /// Yesterday, the weekday within a week, and the date before that.
    static func dateLabel(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        switch ConversationSection.period(for: date, now: now, calendar: calendar) {
        case .today: date.formatted(date: .omitted, time: .shortened)
        case .yesterday: String(localized: "Yesterday")
        case .thisWeek: date.formatted(.dateTime.weekday(.wide))
        case .pinned, .earlier: date.formatted(date: .abbreviated, time: .omitted)
        }
    }
}

// MARK: - Private

private extension KagentSessionRow {
    var title: String {
        session.name.isEmpty ? String(localized: "Untitled") : session.name
    }

    var icon: some View {
        Image(systemName: "sparkles")
            .accessibilityHidden(true)
            .font(.system(size: 14))
            .foregroundStyle(Color.appAccent)
#if os(macOS)
            .frame(width: 28, height: 28)
#else
            .frame(width: 32, height: 32)
#endif
            .glassEffect(.regular, in: .circle)
    }

    var metadata: some View {
        VStack(alignment: .leading, spacing: 4) {
            FlowLayout(spacing: 4) {
                if let updatedAt = session.updatedAt {
                    Text(verbatim: Self.dateLabel(for: updatedAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 180, alignment: .leading)
                        .padding(.vertical, 2)
                }
                // A session that is running or waiting shows that in the mark instead.
                if session.activityMark(for: activity) == nil, let stateLabel {
                    Text(verbatim: stateLabel)
                        .font(.caption2)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.secondary.opacity(0.12), in: .capsule)
                }
            }
            // A failure reason is the server's own text: already bounded, and shown as plain data.
            if let reason = session.displayFailureMessage {
                Text(verbatim: reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
        .padding(.top, 2)
    }

    /// Only a session that is not plainly ready gets a badge: its state, or the lifecycle
    /// operation in progress that explains it.
    var stateLabel: String? {
        session.lifecycleBadge
    }

    /// A run going on spins; under Reduce Motion it is a word instead, since the spinner is
    /// animation the system does not stop for that setting. A run waiting for the user is a word
    /// the whole time, so it is never told apart by motion alone.
    @ViewBuilder
    func activityMark(_ mark: KagentSessionActivityMark) -> some View {
        if mark == .running && !reduceMotion {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(mark.label)
        } else {
            badge(mark.label)
        }
    }

    func badge(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption2)
            .fontWeight(.medium)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.secondary.opacity(0.12), in: .capsule)
    }
}

#Preview {
    List {
        KagentSessionRow(session: KagentSessionSummary(
            id: "s-1", agentID: "kagent/coder", name: "Weather in Oslo", state: .ready,
            updatedAt: Date().addingTimeInterval(-3_600), failureMessage: nil
        ))
        KagentSessionRow(session: KagentSessionSummary(
            id: "s-2", agentID: "kagent/coder", name: "Draft the release", state: .creating,
            operation: .create, updatedAt: Date(), failureMessage: nil
        ))
        KagentSessionRow(session: KagentSessionSummary(
            id: "s-3", agentID: "kagent/coder", name: "Refactor the store", state: .suspended,
            operation: .resume, updatedAt: Date().addingTimeInterval(-7_200), failureMessage: nil
        ))
        KagentSessionRow(session: KagentSessionSummary(
            id: "s-4", agentID: "kagent/coder", name: "", state: .failed,
            updatedAt: Date().addingTimeInterval(-86_400 * 3),
            failureMessage: "the runtime pod exited with code 137 after the model call"
        ))
        KagentSessionRow(session: KagentSessionSummary(
            id: "s-5", agentID: "kagent/coder", name: "Crashed once", state: .failed,
            operation: .revert, updatedAt: Date().addingTimeInterval(-86_400 * 5),
            failureMessage: String(repeating: "Crashed. ", count: 40)
        ))
        KagentSessionRow(session: KagentSessionSummary(
            id: "s-6", agentID: "kagent/coder", name: "Old notes", state: .deleting,
            operation: .delete, updatedAt: Date().addingTimeInterval(-86_400 * 9), failureMessage: nil
        ))
    }
    .listStyle(.plain)
}

#Preview("Running and waiting") {
    activityPreviewList
}

private var activityPreviewList: some View {
    List(activityPreviewRows.indices, id: \.self) { index in
        let row = activityPreviewRows[index]
        KagentSessionRow(session: row.session, activity: row.activity)
    }
    .listStyle(.plain)
}

/// A session that is running, one whose lifecycle badge gives way to a run, one waiting for an
/// answer, and a failed one whose badge wins over both.
private let activityPreviewRows: [(session: KagentSessionSummary, activity: KagentActiveSession?)] = [
    (
        runningSession("s-1", "Weather in Oslo"),
        KagentActiveSession(sessionID: "s-1", state: .working)
    ),
    (
        runningSession("s-2", "Draft the release", state: .suspended, operation: .resume),
        KagentActiveSession(sessionID: "s-2", state: .working)
    ),
    (
        runningSession("s-3", "Refactor the store"),
        KagentActiveSession(sessionID: "s-3", state: .inputRequired)
    ),
    (
        runningSession("s-4", "Crashed once", state: .failed),
        KagentActiveSession(sessionID: "s-4", state: .working)
    )
]

private func runningSession(
    _ id: String, _ name: String, state: KagentSessionState = .ready, operation: KagentSessionOperation = .noOperation
) -> KagentSessionSummary {
    KagentSessionSummary(
        id: id, agentID: "kagent/coder", name: name, state: state, operation: operation,
        updatedAt: Date(), failureMessage: nil
    )
}

//
//  KagentSessionRow.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// One chat in an agent's chat list, drawn like a row of the Chats history: the icon, the title,
/// and the time it was last updated. kagent stores no message on a session, so there is no preview.
struct KagentSessionRow: View {
    // MARK: - Properties

    let session: KagentSessionSummary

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
        }
        .padding(.horizontal, 12)
#if os(macOS)
        .padding(.vertical, 6)
#else
        .padding(.vertical, 8)
#endif
        .contentShape(RoundedRectangle(cornerRadius: 14))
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
                if let stateLabel {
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

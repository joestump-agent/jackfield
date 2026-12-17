//
//  KagentAgentRow.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// One agent in the Agents tab: its name, and its namespace and description below. An agent with
/// a session running shows a spinner, and one waiting for an answer shows a waiting mark instead.
struct KagentAgentRow: View {
    // MARK: - Properties

    let agent: KagentAgentSummary
    /// The namespace is shown only when the list holds more than one, so it tells rows apart.
    let showsNamespace: Bool
    /// What is running or waiting for the user. An idle agent shows no mark.
    var activity: KagentAgentActivity = KagentAgentActivity(sessions: [])

    // MARK: - View

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: agent.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                if let detail = Self.detail(agent: agent, showsNamespace: showsNamespace) {
                    Text(verbatim: detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !activity.isIdle {
                KagentAgentActivityMark(activity: activity)
            }
        }
        .padding(.vertical, 2)
        // A plain button is hit only where it draws; the row is tappable across its width.
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(agent: agent, showsNamespace: showsNamespace, activity: activity))
    }

    // MARK: - Accessibility

    /// What VoiceOver reads for the row: the name, then the state when there is one, then the
    /// namespace and description.
    static func accessibilityLabel(
        agent: KagentAgentSummary, showsNamespace: Bool, activity: KagentAgentActivity
    ) -> String {
        var parts = [agent.name]
        if !activity.isIdle {
            parts.append(activity.label)
        }
        if let detail = detail(agent: agent, showsNamespace: showsNamespace) {
            parts.append(detail)
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Private

private extension KagentAgentRow {
    static func detail(agent: KagentAgentSummary, showsNamespace: Bool) -> String? {
        var parts: [String] = []
        if showsNamespace, !agent.namespace.isEmpty {
            parts.append(agent.namespace)
        }
        if let description = agent.description, !description.isEmpty {
            parts.append(description)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The mark beside an agent that has work in progress. The spinner is replaced by a still symbol
/// under Reduce Motion.
private struct KagentAgentActivityMark: View {
    // MARK: - Properties

    let activity: KagentAgentActivity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // MARK: - View

    var body: some View {
        HStack(spacing: 4) {
            if activity.isWaiting {
                Image(systemName: "questionmark.bubble")
                    .foregroundStyle(.orange)
                Text(activity.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if reduceMotion {
                Image(systemName: "hourglass")
                    .foregroundStyle(.secondary)
                runningCount
            } else {
                ProgressView()
                    .controlSize(.small)
                runningCount
            }
        }
        .padding(.trailing, 2)
    }

    /// The count is written only when more than one session runs.
    @ViewBuilder
    var runningCount: some View {
        if activity.runningCount > 1 {
            Text(verbatim: String(activity.runningCount))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    List {
        KagentAgentRow(
            agent: KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer",
                                      description: "Reviews pull requests and flags risky changes."),
            showsNamespace: true
        )
        KagentAgentRow(
            agent: KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer",
                                      description: "Reviews pull requests and flags risky changes."),
            showsNamespace: true,
            activity: KagentAgentActivity(sessions: [KagentActiveSession(sessionID: "s-1", state: .working)])
        )
        KagentAgentRow(
            agent: KagentAgentSummary(id: "default/coder", namespace: "default", name: "Coder",
                                      description: "Writes the code you ask for."),
            showsNamespace: true,
            activity: KagentAgentActivity(sessions: [
                KagentActiveSession(sessionID: "s-1", state: .working),
                KagentActiveSession(sessionID: "s-2", state: .submitted),
                KagentActiveSession(sessionID: "s-3", state: .working)
            ])
        )
        KagentAgentRow(
            agent: KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support"),
            showsNamespace: true,
            activity: KagentAgentActivity(sessions: [
                KagentActiveSession(sessionID: "s-1", state: .inputRequired),
                KagentActiveSession(sessionID: "s-2", state: .working)
            ])
        )
    }
}

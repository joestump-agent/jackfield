//
//  KagentAgentRow.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// One agent in the Agents tab: its name, and its namespace and description below.
struct KagentAgentRow: View {
    // MARK: - Properties

    let agent: KagentAgentSummary
    /// The namespace is shown only when the list holds more than one, so it tells rows apart.
    let showsNamespace: Bool

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: agent.name)
                .font(.body)
                .foregroundStyle(.primary)
            if let detail {
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        // A plain button is hit only where it draws; the row is tappable across its width.
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Private

private extension KagentAgentRow {
    var detail: String? {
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

#Preview {
    List {
        KagentAgentRow(
            agent: KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer",
                                      description: "Reviews pull requests and flags risky changes."),
            showsNamespace: true
        )
    }
}

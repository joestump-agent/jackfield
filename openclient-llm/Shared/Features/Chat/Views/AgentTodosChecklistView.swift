//
//  AgentTodosChecklistView.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// The checklist a `todos` call carries, shown in an expanded activity row: one row per item with a
/// status symbol, completed items struck through.
struct AgentTodosChecklistView: View {
    // MARK: - Properties

    let items: [TodoChecklistItem]

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                itemRow(item)
            }
        }
    }

    // MARK: - Private

    private func itemRow(_ item: TodoChecklistItem) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: item.status.symbolName)
                .font(.body)
                .imageScale(.small)
                .foregroundStyle(
                    item.status == .completed ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.4))
                )
                .frame(width: 16, alignment: .center)
                .accessibilityHidden(true)

            Text(item.content)
                .font(.callout)
                .strikethrough(item.status == .completed)
                .opacity(item.status == .completed ? 0.6 : 1)
                .textSelection(.enabled)
                .accessibilityValue(item.status.resultLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Previews

#Preview("Todos checklist") {
    AgentTodosChecklistView(items: [
        TodoChecklistItem(content: "Draft the outline", status: .completed),
        TodoChecklistItem(content: "Write the introduction", status: .inProgress),
        TodoChecklistItem(content: "Proofread the final draft", status: .pending)
    ])
    .padding()
    .frame(width: 360)
}

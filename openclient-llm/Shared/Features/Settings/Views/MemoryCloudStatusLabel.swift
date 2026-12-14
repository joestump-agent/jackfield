//
//  MemoryCloudStatusLabel.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// Explains why a memory is locked or not synced.
struct MemoryCloudStatusLabel: View {
    // MARK: - Properties

    let status: MemoryCloudItemStatus

    // MARK: - View

    var body: some View {
        // A `Label` in a list row reserves the wide icon column of the list.
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: icon)
                .accessibilityHidden(true)
            Text(message)
        }
        .font(.caption)
        .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
    }

    // MARK: - Private

    private var isError: Bool {
        switch status {
        case .refused, .conflict, .rejected: true
        case .teammate, .pending: false
        }
    }

    private var icon: String {
        switch status {
        case .teammate: "lock"
        case .pending: "arrow.triangle.2.circlepath"
        case .refused, .conflict, .rejected: "exclamationmark.triangle"
        }
    }

    private var message: String {
        switch status {
        case .teammate:
            String(localized: "Only its owner can change this memory.")
        case .pending:
            String(localized: "Not synced yet. Jackfield will try again.")
        case .refused:
            String(localized: "LiteLLM refused this change because the memory belongs to someone else.")
        case .conflict:
            String(localized: "Not synced. Another LiteLLM user already stores this memory.")
        case .rejected:
            String(localized: "Not synced. LiteLLM did not accept this memory.")
        }
    }
}

#Preview {
    List {
        MemoryCloudStatusLabel(status: .teammate)
        MemoryCloudStatusLabel(status: .pending)
        MemoryCloudStatusLabel(status: .conflict)
    }
}

//
//  AgentToolPayloadView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// A titled block of tool arguments or result text, shown verbatim in a scrollable monospaced field.
struct AgentToolPayloadView: View {
    // MARK: - Properties

    let title: String
    let text: String

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: 160)
            .payloadFieldStyle()
        }
    }
}

// MARK: - Payload field style

extension View {
    /// Styles a two-axis scroll view that shows verbatim tool text. Such a scroll view centers content smaller than
    /// itself, and the fill has to follow the color scheme to stay visible on dark cards.
    func payloadFieldStyle() -> some View {
        defaultScrollAnchor(.topLeading, for: .alignment)
            .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 8))
    }
}

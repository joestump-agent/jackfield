//
//  AgentActivityRowView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// Shared metrics for the agent activity feed, so thinking chips and tool rows line up across rounds.
enum AgentActivityLayout {
    /// Gap between consecutive activity rows, within a round card and across adjacent cards.
    static let rowSpacing: CGFloat = 8
    static let cornerRadius: CGFloat = 12
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 8
}

/// The collapsed header of one activity row: a thinking chip or a tool call.
///
/// Active rows show their symbol in the accent color and their title in the primary color, with a gentle symbol pulse.
/// Finished rows fade both to a lighter accent; the status symbol and chevron keep full strength.
struct AgentActivityRowHeader<Status: View>: View {
    // MARK: - Properties

    let symbolName: String
    let title: String
    var titleFont: Font = .caption
    /// An MCP server's brand icon, which replaces the system symbol once it has loaded.
    var serverIconReference: MCPServerIconReference? = nil
    let isActive: Bool
    let isExpanded: Bool
    @ViewBuilder let status: Status
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // MARK: - View

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                rowSymbol
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appAccent)
                    .frame(width: 16)
                Text(title)
                    .font(titleFont)
                    .fontWeight(.medium)
                    .foregroundStyle(isActive ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.appAccent))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .opacity(isActive ? 1 : 0.5)
            status
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .padding(.horizontal, AgentActivityLayout.horizontalPadding)
        .padding(.vertical, AgentActivityLayout.verticalPadding)
        .contentShape(.rect)
        .animation(.easeInOut(duration: 0.4), value: isActive)
    }
    // MARK: - Private

    /// The server's brand icon, falling back to the system symbol while it loads and when none matches.
    @ViewBuilder
    private var rowSymbol: some View {
        if let serverIconReference {
            MCPServerIconView(reference: serverIconReference, fallbackSystemImage: symbolName, size: 16)
        } else {
            Image(systemName: symbolName)
                .symbolEffect(.pulse, options: .repeat(.continuous), isActive: isActive && !reduceMotion)
        }
    }
}

extension AgentActivityRowHeader where Status == EmptyView {
    init(
        symbolName: String,
        title: String,
        serverIconReference: MCPServerIconReference? = nil,
        isActive: Bool,
        isExpanded: Bool
    ) {
        self.init(
            symbolName: symbolName,
            title: title,
            serverIconReference: serverIconReference,
            isActive: isActive,
            isExpanded: isExpanded
        ) {
            EmptyView()
        }
    }
}

/// A collapsible Thinking row that matches the tool-call rows of the activity feed.
struct AgentThinkingRowView: View {
    // MARK: - Properties

    let reasoning: String
    let isActive: Bool
    @Binding var isExpanded: Bool

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                AgentActivityRowHeader(
                    symbolName: "brain",
                    title: String(localized: "Thinking"),
                    isActive: isActive,
                    isExpanded: isExpanded
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Thinking"))
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityHint(String(localized: "Shows the model's reasoning."))

            if isExpanded {
                ScrollView {
                    Text(reasoning)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 6)
                }
                .frame(maxHeight: 200)
                .padding(.horizontal, AgentActivityLayout.horizontalPadding)
                .padding(.bottom, AgentActivityLayout.verticalPadding)
            }
        }
        .agentActivitySurface()
    }
}

extension View {
    /// The solid rounded fill shared by every activity row, uniform from edge to edge in light and dark mode.
    func agentActivitySurface() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.tertiary, in: .rect(cornerRadius: AgentActivityLayout.cornerRadius))
    }
}

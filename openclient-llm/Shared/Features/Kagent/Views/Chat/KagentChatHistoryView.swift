//
//  KagentChatHistoryView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The sessions the signed-in user holds with this agent. Picking one reopens it from the server.
struct KagentChatHistoryView: View {
    // MARK: - Properties

    let viewModel: KagentChatViewModel
    @Binding var isPresented: Bool

    // MARK: - View

    var body: some View {
        NavigationStack {
            List {
                switch viewModel.historyState {
                case .idle, .loading:
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(String(localized: "Loading chats..."))
                            .foregroundStyle(.secondary)
                    }
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                case .loaded:
                    if viewModel.hasHistory {
                        ForEach(viewModel.historySessions) { session in
                            Button {
                                open(session)
                            } label: {
                                KagentChatHistoryRow(session: session, isSelected: session.id == viewModel.session?.id)
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Text(String(localized: "No chats with this agent yet."))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(String(localized: "History"))
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        viewModel.send(.historyRefreshTapped)
                    } label: {
                        Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
                    }
                    .accessibilityLabel(String(localized: "Refresh"))

                    Button {
                        viewModel.send(.newChatTapped)
                        isPresented = false
                    } label: {
                        Label(String(localized: "New Chat"), systemImage: "square.and.pencil")
                    }
                    .accessibilityLabel(String(localized: "New Chat"))
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done")) { isPresented = false }
                }
            }
#if os(macOS)
            .frame(minWidth: 380, minHeight: 440)
#endif
        }
    }

    // MARK: - Private

    private func open(_ session: KagentSessionSummary) {
        viewModel.send(.sessionSelected(session))
        isPresented = false
    }
}

// MARK: - Row

private struct KagentChatHistoryRow: View {
    let session: KagentSessionSummary
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(session.name.isEmpty ? String(localized: "Untitled") : session.name)
                .lineLimit(1)
                .foregroundStyle(.primary)
            if let updatedAt = session.updatedAt {
                Text(updatedAt, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel(session.name.isEmpty ? String(localized: "Untitled") : session.name)
    }
}

//
//  A2UISamplesView.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import A2UISwiftUI
import SwiftUI

/// Debug-only screen that renders the bundled A2UI sample stream: the sample's v1.0 messages
/// are folded into a surface by the SDK's `MessageProcessor`, and `Surface` renders it with
/// the Basic Catalog SwiftUI components.
struct A2UISamplesView: View {
    // MARK: - Properties

    @State private var viewModel = A2UISamplesViewModel()

    // MARK: - View

    var body: some View {
        content
            .task {
                viewModel.send(.viewAppeared)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView()
                .accessibilityLabel(String(localized: "Loading sample..."))
                .tint(.secondary)
        case .loaded(let loadedState):
            loadedSample(loadedState)
        case .failed(let message):
            ContentUnavailableView(
                String(localized: "Sample Failed to Load"),
                systemImage: "exclamationmark.triangle",
                description: Text(message)
            )
        }
    }

    @ViewBuilder
    private func loadedSample(_ loadedState: A2UISamplesViewModel.LoadedState) -> some View {
        Form {
            Section {
                LabeledContent("Sample") { Text(loadedState.sampleName) }
                LabeledContent("Description") { Text(loadedState.sampleDescription) }
                LabeledContent("Messages Processed") {
                    Text(loadedState.processedMessageCount, format: .number)
                }
                if let surfaceViewModel = loadedState.surfaceViewModel {
                    LabeledContent("Surface") { Text(surfaceViewModel.surfaceID) }
                    LabeledContent("Protocol Version") {
                        Text(surfaceViewModel.protocolVersion.rawValue)
                    }
                }
            } footer: {
                Text(
                    String(
                        localized: "Sample messages create a surface and stream components into it."
                    )
                )
            }

            Section {
                if let surfaceViewModel = loadedState.surfaceViewModel {
                    Surface(viewModel: surfaceViewModel, catalogs: viewModel.catalogs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } else {
                    Text(String(localized: "The sample stream did not create a surface."))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(String(localized: "Rendered Surface"))
            }
        }
#if os(iOS)
        .scrollDismissesKeyboard(.immediately)
#elseif os(macOS)
        .formStyle(.grouped)
#endif
    }
}

// MARK: - Previews

#Preview("Compact") {
    NavigationStack {
        A2UISamplesView()
            .navigationTitle(String(localized: "A2UI Samples"))
    }
}

#Preview("Regular") {
    NavigationStack {
        A2UISamplesView()
            .navigationTitle(String(localized: "A2UI Samples"))
    }
    .frame(width: 800, height: 600)
}

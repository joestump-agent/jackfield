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

/// Debug-only screen that renders the bundled A2UI sample streams: the sample's v1.0 messages
/// are folded into a surface by the SDK's `MessageProcessor`, and `Surface` renders it with the
/// Jackfield Liquid Glass catalog or, as a fallback, the Basic Catalog SwiftUI components.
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
            renderingSection
            sampleInfoSection(loadedState)
            renderedSurfaceSection(loadedState)
        }
#if os(iOS)
        .scrollDismissesKeyboard(.immediately)
#elseif os(macOS)
        .formStyle(.grouped)
#endif
    }

    private var renderingSection: some View {
        Section {
            Picker("Sample", selection: sampleSelection) {
                ForEach(A2UISamplesViewModel.Sample.allCases) { sample in
                    Text(sample.displayName).tag(sample)
                }
            }
            Picker("Catalog", selection: catalogSelection) {
                ForEach(A2UISamplesViewModel.CatalogChoice.allCases) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
        } header: {
            Text(String(localized: "Rendering"))
        } footer: {
            Text(
                String(
                    localized: "The same stream renders under Jackfield's catalog or the Basic Catalog fallback."
                )
            )
        }
    }

    @ViewBuilder
    private func sampleInfoSection(_ loadedState: A2UISamplesViewModel.LoadedState) -> some View {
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
                LabeledContent("Catalog") { Text(loadedState.renderedCatalogID) }
            }
        } footer: {
            Text(
                String(
                    localized: "Sample messages create a surface and stream components into it."
                )
            )
        }
    }

    @ViewBuilder
    private func renderedSurfaceSection(
        _ loadedState: A2UISamplesViewModel.LoadedState
    ) -> some View {
        Section {
            if let surfaceViewModel = loadedState.surfaceViewModel {
                Surface(
                    viewModel: surfaceViewModel,
                    catalogs: viewModel.catalogs,
                    defaultCatalogID: loadedState.renderedCatalogID
                )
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

    private var sampleSelection: Binding<A2UISamplesViewModel.Sample> {
        Binding(
            get: { viewModel.selectedSample },
            set: { viewModel.send(.selectSample($0)) }
        )
    }

    private var catalogSelection: Binding<A2UISamplesViewModel.CatalogChoice> {
        Binding(
            get: { viewModel.selectedCatalog },
            set: { viewModel.send(.selectCatalog($0)) }
        )
    }
}

// MARK: - Previews

#Preview("Compact (iPhone)") {
    NavigationStack {
        A2UISamplesView()
            .navigationTitle(String(localized: "A2UI Samples"))
    }
    .frame(width: 402, height: 874)
}

#Preview("Regular (Mac)") {
    NavigationStack {
        A2UISamplesView()
            .navigationTitle(String(localized: "A2UI Samples"))
    }
    .frame(width: 1000, height: 700)
}

#Preview("Regular (Mac, Dark)") {
    NavigationStack {
        A2UISamplesView()
            .navigationTitle(String(localized: "A2UI Samples"))
    }
    .frame(width: 1000, height: 700)
    .environment(\.colorScheme, .dark)
}

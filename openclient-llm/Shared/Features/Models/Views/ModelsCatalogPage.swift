//
//  ModelsCatalogPage.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A page of Settings > Models that lists server models. It shows the catalog's loading, no
/// server, no models and error states, offers refresh, and presents model details.
struct ModelsCatalogPage<Content: View, SupplementaryContent: View>: View {
    // MARK: - Properties

    let viewModel: ModelsViewModel
    let presentation: ModelsPagePresentation
    /// True when the page keeps its rows, and its supplementary content, while the catalog loads.
    /// Otherwise a centered spinner stands in for the page.
    let keepsContentWhileLoading: Bool
    @ViewBuilder let content: (ModelsViewModel.LoadedState?) -> Content
    @ViewBuilder let supplementaryContent: () -> SupplementaryContent

    @State private var isPullRefreshing = false

    // MARK: - Init

    init(
        viewModel: ModelsViewModel,
        presentation: ModelsPagePresentation,
        keepsContentWhileLoading: Bool = false,
        @ViewBuilder content: @escaping (ModelsViewModel.LoadedState?) -> Content
    ) where SupplementaryContent == EmptyView {
        self.init(
            viewModel: viewModel,
            presentation: presentation,
            keepsContentWhileLoading: keepsContentWhileLoading,
            content: content,
            supplementaryContent: { EmptyView() }
        )
    }

    init(
        viewModel: ModelsViewModel,
        presentation: ModelsPagePresentation,
        keepsContentWhileLoading: Bool = false,
        @ViewBuilder content: @escaping (ModelsViewModel.LoadedState?) -> Content,
        @ViewBuilder supplementaryContent: @escaping () -> SupplementaryContent
    ) {
        self.viewModel = viewModel
        self.presentation = presentation
        self.keepsContentWhileLoading = keepsContentWhileLoading
        self.content = content
        self.supplementaryContent = supplementaryContent
    }

    // MARK: - View

    var body: some View {
        @Bindable var presentation = presentation

        Group {
            if let loadedState = loadedState {
                catalogForm {
                    if let notice = ModelsCatalogNotice.notice(for: loadedState) {
                        notice.section(retry: refresh)
                    }
                    content(loadedState)
                    supplementaryContent()
                }
            } else if keepsContentWhileLoading {
                catalogForm {
                    loadingSection
                    supplementaryContent()
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(String(localized: "Loading models..."))
                    .tint(.secondary)
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                let showsProgress = loadedState != nil && viewModel.isLoadingModels && !isPullRefreshing
                ToolbarRefreshButton(isRefreshing: showsProgress, action: refresh)
                    .disabled(loadedState == nil || isPullRefreshing)
            }
        }
        .sheet(item: $presentation.modelForDetail) { selection in
            switch selection {
            case .server(let model, let serverBaseURL):
                ModelDetailView(model: model) { capabilities in
                    viewModel.send(.modelCapabilitiesChanged(model.id, capabilities, serverBaseURL: serverBaseURL))
                }
            }
        }
    }

    // MARK: - Private

    private var loadedState: ModelsViewModel.LoadedState? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        return loadedState
    }

    private func refresh() {
        viewModel.send(.refreshTapped)
    }

    private var loadingSection: some View {
        Section {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

// MARK: - Form

private extension ModelsCatalogPage {
    func catalogForm(@ViewBuilder sections: () -> some View) -> some View {
#if os(iOS)
        List { sections() }
            .refreshable {
                isPullRefreshing = true
                defer { isPullRefreshing = false }
                await viewModel.refreshAsync()
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .background {
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Color(uiColor: .systemGroupedBackground)
                        .ignoresSafeArea()
                }
            }
#else
        Form { sections() }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity)
#endif
    }
}

// MARK: - Notice

extension ModelsCatalogNotice {
    /// The section shown first on a Models page when the server catalog cannot be listed.
    func section(retry: @escaping () -> Void) -> some View {
        Section("Server") {
            switch self {
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                Button("Retry", action: retry)
            case .serverNotConfigured:
                Text("Add a server in Settings > Server to use server models.")
                    .foregroundStyle(.secondary)
            case .noModelsReturned:
                Text("The server returned no models.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

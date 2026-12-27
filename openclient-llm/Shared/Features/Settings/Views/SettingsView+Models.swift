//
//  SettingsView+Models.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - Models

extension SettingsView {
    /// Settings > Models: a row per page, each with the choice it controls once the catalog is loaded.
    var modelsPage: some View {
        modelsCatalogPage(keepsContentWhileLoading: true) { loadedState in
            Section {
                ForEach(SettingsModelsRow.allCases, id: \.self) { row in
                    settingsPushedRow(
                        title: row.title,
                        systemImage: row.systemImage,
                        destination: row.destination,
                        status: loadedState.flatMap { row.status(loadedState: $0) }
                    )
                }
            }
        }
    }

    /// The Models page, or one of the Chat, Images and Speech pages it pushes, plus the
    /// Customization picker that Personalization pushes.
    @ViewBuilder
    func modelsDestinationPage(
        _ destination: SettingsDestination,
        settingsLoadedState: SettingsViewModel.LoadedState
    ) -> some View {
        switch destination {
        case .models:
            modelsPage
        case .modelsChat:
            modelsChatPage
        case .modelsImages:
            modelsImagesPage
        case .modelsSpeech:
            modelsSpeechPage(settingsLoadedState: settingsLoadedState)
        case .modelsCustomization:
            modelsCustomizationPage
        default:
            EmptyView()
        }
    }

    /// Settings > Models > Chat: Model Parameters, then the Local and Cloud models.
    var modelsChatPage: some View {
        modelsCatalogPage { loadedState in
            if let loadedState {
                modelParametersRow
                modelsSections.chatSections(loadedState)
            }
        }
    }

    /// Settings > Models > Images: the image generation and vision delegates.
    var modelsImagesPage: some View {
        modelsCatalogPage { loadedState in
            if let loadedState {
                modelsSections.imageSections(loadedState)
            }
        }
    }

    /// Settings > Personalization > Customization: the background model that writes conversation
    /// metadata and generates session starters.
    var modelsCustomizationPage: some View {
        modelsCatalogPage { loadedState in
            if let loadedState {
                modelsSections.customizationSections(loadedState)
            }
        }
    }

    /// Settings > Models > Speech: the speech models, then the speech server.
    func modelsSpeechPage(settingsLoadedState: SettingsViewModel.LoadedState) -> some View {
        ModelsCatalogPage(
            viewModel: modelsViewModel,
            presentation: modelsPresentation,
            keepsContentWhileLoading: true
        ) { loadedState in
            if let loadedState {
                modelsSections.speechSections(loadedState)
            }
        } supplementaryContent: {
            // The speech server does not depend on the chat server's catalog.
            speechServerSection(settingsLoadedState)
        }
    }

    func modelsCatalogPage<Content: View>(
        keepsContentWhileLoading: Bool = false,
        @ViewBuilder content: @escaping (ModelsViewModel.LoadedState?) -> Content
    ) -> some View {
        ModelsCatalogPage(
            viewModel: modelsViewModel,
            presentation: modelsPresentation,
            keepsContentWhileLoading: keepsContentWhileLoading,
            content: content
        )
    }

    var modelsSections: ModelsPage {
        ModelsPage(
            sendEvent: modelsViewModel.send,
            presentation: modelsPresentation,
            isPlayingVoicePreview: { modelId in
                modelsViewModel.isPlayingVoicePreview && modelsViewModel.voicePreviewModelId == modelId
            }
        )
    }

    /// Opens the global Model Parameters sheet from Settings > Models > Chat.
    var modelParametersRow: some View {
        Button {
            isShowingModelParameters = true
        } label: {
            settingsDestinationLabel("Model Parameters", systemImage: "slider.horizontal.3")
        }
        .buttonStyle(.plain)
    }

    /// Loads the model catalog once per visit to a page that needs it — the Models pages share
    /// one request, and Personalization loads it for its rows — and clears the pages' transient
    /// state when app data is reset.
    func modelsCatalogObservation<Content: View>(_ content: Content, observesCatalog: Bool) -> some View {
        content
            .task {
                guard observesCatalog, ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else {
                    return
                }
                modelsViewModel.send(.viewAppeared)
            }
            .onReceive(NotificationCenter.default.publisher(for: .appDataDidReset)) { _ in
                modelsPresentation.reset()
            }
    }
}

extension SettingsModelsRow {
    /// The row's current choice, from a catalog that is already loaded.
    func status(loadedState: ModelsViewModel.LoadedState) -> String? {
        switch self {
        case .chat:
            ModelsRowStatus.chat(loadedState: loadedState)
        case .images:
            ModelsRowStatus.images(loadedState: loadedState)
        case .speech:
            nil
        }
    }
}

//
//  SettingsView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import TipKit

/// The requested Settings page shared by the chat and its existing presentation.
@Observable
@MainActor
final class SettingsDestinationRequest {
    static let shared = SettingsDestinationRequest()

    var requestedDestination: SettingsDestination?

    private init() {}
}

/// The Settings hub: a root list of destinations, each pushing a page that holds that topic's
/// sections. Sheets, alerts and lifecycle observers hang off the navigation stack, so they apply
/// from every page and run once per visit to Settings.
struct SettingsView: View {
    // MARK: - Properties

    @State var viewModel = SettingsViewModel()
    /// Serves the Models pages and their row statuses with one catalog.
    @State var modelsViewModel = ModelsViewModel()
    @State var modelsPresentation = ModelsPagePresentation()
    @State var serverURL: String = ""
    @State var apiKey: String = ""
    @State var isAPIKeyVisible = false
    @State var isSpeechServerAPIKeyVisible = false
    @State var isShowingAdvancedServerSettings = false
    @State var isShowingUserProfile = false
    @State var isShowingMemory = false
    @State var isShowingTools = false
    @State var isShowingModelParameters = false
    @State var isShowingCloudData = false
    @State var isShowingHelp = false
    @State var showResetAlert = false
    @State var mcpServerSheet: MCPServerInfo?
    @State var isPersonalBearerTokenVisible = false
    @State var isShowingSkills = false
    @State var isShowingSkillFileImporter = false
    @State var skillPendingDeletion: SkillInfo?
    @State var isShowingSkillHub = false
    @State var presentedWebURL: WebDestination?
    @State var canShowMemoryTip = false
    @State private var shouldRequestReviewAfterSync = false
    /// The pushed pages, root excluded. The root list and pages append to it.
    @State var path: [SettingsDestination] = []
    @Binding private var requestedDestination: SettingsDestination?
    @FocusState var focusedField: Field?
    @Environment(\.scenePhase) private var scenePhase
    let liteLLMHintText = String(localized: "Optimised for LiteLLM. Any OpenAI-compatible server also works.")
    private let settingsManager: SettingsManagerProtocol = SettingsManager()
    private let appReviewManager: AppReviewManagerProtocol = AppReviewManager()

    enum Field {
        case serverURL
        case apiKey
        case speechServerURL
        case speechServerAPIKey
        case speechServerTranscriptionModel
        case speechServerSpeechModel
        case speechServerVoice
    }

    // MARK: - Init

    /// The caller sets `requestedDestination` to open a page. It is cleared once the page is
    /// requested.
    init(
        requestedDestination: Binding<SettingsDestination?> = .constant(nil),
        modelsViewModel: ModelsViewModel? = nil
    ) {
        _requestedDestination = requestedDestination
        if let modelsViewModel {
            _modelsViewModel = State(initialValue: modelsViewModel)
        }
    }

    // MARK: - View

    var body: some View {
        let stack = NavigationStack(path: $path) {
            settingsContent
                .navigationDestination(for: SettingsDestination.self) { destination in
                    destinationPage(destination)
                }
        }
        // Sheets and alerts first, then the lifecycle observers, so an alert presents from any page.
        return settingsLifecycle(settingsAlerts(settingsSheets(stack)))
    }

    func synchronizeAppData() {
        shouldRequestReviewAfterSync = true
        viewModel.send(.syncNowTapped)
    }
}

// MARK: - Private

private extension SettingsView {
    var settingsContent: some View {
        Group {
            switch viewModel.state {
            case .loading:
                ProgressView()
                    .accessibilityLabel(String(localized: "Loading settings..."))
                    .tint(.secondary)
            case .loaded(let loadedState):
                settingsRootList(loadedState)
            }
        }
        .navigationTitle(String(localized: "Settings"))
    }

    /// The observers that run once per visit to Settings. They sit on the navigation stack, not on
    /// the root list, which disappears whenever a page is pushed.
    func settingsLifecycle<Content: View>(_ content: Content) -> some View {
        content.task {
            viewModel.send(.viewAppeared)
            if case .loaded(let initialState) = viewModel.state {
                serverURL = initialState.serverURL
                apiKey = initialState.apiKey
            }
            canShowMemoryTip = settingsManager.getHasEnoughConversationsForMemoryTip()
        }
        .onChange(of: requestedDestination, initial: true) { _, destination in
            guard let destination else { return }
            path = [destination]
            requestedDestination = nil
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                viewModel.send(.notificationStatusRefresh)
                viewModel.send(.cloudAvailabilityRefresh)
            }
        }
        .onChange(of: viewModel.state) { _, newState in
            if case .loaded(let loadedState) = newState {
                serverURL = loadedState.serverURL
                apiKey = loadedState.apiKey
                if viewModel.cloudSyncStatus != .synchronizing,
                   let result = loadedState.synchronizationResult,
                   !result.isSuccessful {
                    shouldRequestReviewAfterSync = false
                }
            }
        }
        .onDisappear(perform: requestReviewAfterSuccessfulSyncIfNeeded)
    }

    func requestReviewAfterSuccessfulSyncIfNeeded() {
        guard shouldRequestReviewAfterSync else { return }
        shouldRequestReviewAfterSync = false
        appReviewManager.requestReview()
    }
}

#Preview {
    SettingsView()
}

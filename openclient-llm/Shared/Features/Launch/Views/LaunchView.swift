//
//  LaunchView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

struct LaunchView: View {
    // MARK: - Properties

    @State private var viewModel = LaunchViewModel()
    @State private var pendingSpotlightConversationID: UUID?
    @Environment(\.scenePhase) private var scenePhase

    // MARK: - View

    var body: some View {
        ZStack {
#if os(macOS)
            macOSBody
#else
            iOSBody
#endif

            // Keep the splash mounted while the first-run welcome expands around it.
            if viewModel.state == .loading || viewModel.state == .onboarding {
                OnboardingView(isLaunching: viewModel.state == .loading) {
                    withAnimation(.smooth) {
                        viewModel.send(.onboardingCompleted)
                    }
                }
                .zIndex(1)
                .transition(.opacity.animation(.easeOut(duration: 0.2)))
            }
        }
        .onContinueUserActivity(SpotlightConstants.activityType) { activity in
            guard let identifier = activity.userInfo?[SpotlightConstants.activityIdentifierKey] as? String,
                  let id = UUID(uuidString: identifier) else { return }
            pendingSpotlightConversationID = id
        }
        .task {
            viewModel.send(.viewAppeared)
        }
        .task(id: canSynchronizeMemory) {
            guard canSynchronizeMemory else { return }
            await MemoryCloudSyncScheduler.shared.run()
        }
        .task(id: canRunScheduledTasks) {
            guard canRunScheduledTasks else { return }
            await ScheduledTaskScheduler.shared.run()
        }
        .onDisappear { viewModel.send(.viewDisappeared) }
    }

    // MARK: - iOS

    var iOSBody: some View {
        Group {
            switch viewModel.state {
            case .loading, .onboarding:
                Color.clear
            case .home:
                homeView
            case .resetFailed:
                resetFailureView
            }
        }
    }

    // MARK: - macOS

    var macOSBody: some View {
        ZStack {
            homeView
                .allowsHitTesting(viewModel.state == .home)
                .accessibilityHidden(viewModel.state != .home)
#if os(macOS)
                .toolbar(shouldCoverMacOSHome ? .hidden : .automatic, for: .windowToolbar)
#endif

#if os(macOS)
            if shouldCoverMacOSHome {
                Color(nsColor: .windowBackgroundColor)
                    .ignoresSafeArea()
            }
#endif

            if viewModel.state == .resetFailed {
                resetFailureView
                    .transition(.opacity)
            }
        }
        .animation(.smooth, value: viewModel.state)
    }
}

// MARK: - Private

private extension LaunchView {
    /// Includes `.inactive`, so an unfocused Mac window or Control Center does not restart the schedule.
    var canSynchronizeMemory: Bool {
        viewModel.state == .home && scenePhase != .background
    }

    /// Scheduled tasks run only while the app is on screen, on the same gate as memory sync.
    var canRunScheduledTasks: Bool {
        viewModel.state == .home && scenePhase != .background
    }

    var homeView: some View {
        HomeView(
            pendingSpotlightConversationID: Binding(
                get: { viewModel.state == .home ? pendingSpotlightConversationID : nil },
                set: { pendingSpotlightConversationID = $0 }
            )
        )
    }

    var resetFailureView: some View {
        ContentUnavailableView {
            Label(String(localized: "App Data Reset Failed"), systemImage: "exclamationmark.triangle")
        } description: {
            Text(String(localized: "Some local data could not be reset. No remaining data was discarded."))
        } actions: {
            Button(String(localized: "Retry")) {
                viewModel.send(.resetRetried)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    var shouldCoverMacOSHome: Bool {
        switch viewModel.state {
        case .loading, .onboarding, .resetFailed:
            true
        case .home:
            false
        }
    }
}

#Preview("Onboarding not completed") {
    LaunchView()
}

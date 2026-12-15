//
//  SettingsView+Alerts.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - Alerts

extension SettingsView {
    /// The alerts of Settings. They hang off the navigation stack, so a state-driven one presents
    /// whichever page is on screen.
    func settingsAlerts<Content: View>(_ content: Content) -> some View {
        resetAlert(conflictAlert(accountReviewAlert(content)))
    }

    func accountReviewAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            String(localized: "Review iCloud Account"),
            isPresented: cloudAccountReviewBinding,
            actions: {
                Button(String(localized: "Merge and Enable Sync")) {
                    viewModel.send(.cloudAccountReviewConfirmed)
                }
                Button(String(localized: "Cancel"), role: .cancel) {
                    viewModel.send(.cloudAccountReviewCancelled)
                }
            },
            message: {
                Text(String(
                    localized: """
                    Your local data will be merged into the current iCloud account. \
                    Cancel to keep iCloud Sync disabled.
                    """
                ))
            }
        )
    }

    func conflictAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            String(localized: "Profile Sync Conflict"),
            isPresented: cloudSyncConflictBinding,
            actions: {
                Button(String(localized: "Use Local Data")) {
                    viewModel.send(.cloudSyncConflictResolved(keepLocal: true))
                }
                Button(String(localized: "Use iCloud Data")) {
                    viewModel.send(.cloudSyncConflictResolved(keepLocal: false))
                }
                Button(String(localized: "Cancel"), role: .cancel) {
                    viewModel.send(.cloudSyncConflictCancelled)
                }
            },
            message: {
                Text(String(
                    localized: """
                    Your local profile and iCloud profile have different content with the same revision. \
                    Which profile would you like to keep?
                    """
                ))
            }
        )
    }

    /// The Reset App Data confirmation, reached from Support & About.
    func resetAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            String(localized: "Reset App Data"),
            isPresented: $showResetAlert
        ) {
            Button(String(localized: "Reset"), role: .destructive) {
                canShowMemoryTip = false
                path.removeAll()
                viewModel.send(.resetConfirmed)
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(
                localized: "All local settings and credentials will be deleted. iCloud data will not be affected."
            ))
        }
    }

    var cloudSyncConflictBinding: Binding<Bool> {
        Binding(
            get: {
                guard case .loaded(let loadedState) = viewModel.state else { return false }
                return loadedState.showCloudSyncConflictAlert
            },
            set: { newValue in
                if !newValue {
                    viewModel.send(.cloudSyncConflictCancelled)
                }
            }
        )
    }

    var cloudAccountReviewBinding: Binding<Bool> {
        Binding(
            get: {
                guard case .loaded(let loadedState) = viewModel.state else { return false }
                return loadedState.showCloudAccountReviewAlert
            },
            set: { newValue in
                if !newValue {
                    viewModel.send(.cloudAccountReviewDismissed)
                }
            }
        )
    }
}

//
//  SettingsView+General.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - General

extension SettingsView {
    func chatSection(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Section {
            Button {
                isShowingModelParameters = true
            } label: {
                settingsDestinationLabel("Model Parameters", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.plain)

            Toggle(isOn: Binding(
                get: { loadedState.showTokenUsage },
                set: { viewModel.send(.showTokenUsageToggled($0)) }
            )) {
                Label(String(localized: "Show Token Usage"), systemImage: "number")
            }
            agentDebugDetailsToggle(loadedState)
#if os(iOS)
            Toggle(isOn: Binding(
                get: { loadedState.isPrivacyScreenEnabled },
                set: { viewModel.send(.privacyScreenToggled($0)) }
            )) {
                Label(String(localized: "Hide Content in App Switcher"), systemImage: "lock.shield")
            }
#endif
            switch loadedState.notificationPermissionStatus {
            case .authorized:
                Label(String(localized: "Notifications enabled"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .denied:
                Label(String(localized: "Notifications disabled"), systemImage: "bell.slash")
                    .foregroundStyle(.secondary)
#if os(iOS)
                Button {
                    guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                } label: {
                    settingsDestinationLabel("Open Settings", systemImage: "gearshape", isExternal: true)
                }
                .buttonStyle(.plain)
#endif
            case .notDetermined:
                Label(String(localized: "Notifications not authorized"), systemImage: "bell.badge.slash")
                    .foregroundStyle(.secondary)
                enableNotificationsButton()
            }
        } header: {
            Text(String(localized: "Chat"))
        } footer: {
            Text(String(localized: "Sent when a response finishes while the app is in the background."))
        }
    }

    func enableNotificationsButton() -> some View {
        Button {
            viewModel.send(.requestNotificationPermissionTapped)
        } label: {
            Label(String(localized: "Enable Notifications"), systemImage: "bell")
        }
#if os(macOS)
        .buttonStyle(.bordered)
#else
        .buttonStyle(.automatic)
        .tint(.primary)
#endif
    }
}

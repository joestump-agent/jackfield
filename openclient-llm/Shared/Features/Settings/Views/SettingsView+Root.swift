//
//  SettingsView+Root.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import TipKit

// MARK: - Root list

extension SettingsView {
    /// The root of the Settings hub: the App Icon section, then one row per destination.
    func settingsRootList(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        settingsForm {
            appIconSection(loadedState)
            ForEach(Array(SettingsDestination.rootGroups.enumerated()), id: \.offset) { _, group in
                Section {
                    ForEach(group, id: \.self) { destination in
                        settingsRootRow(destination, status: rootRowStatus(destination, loadedState: loadedState))
                    }
                }
            }
        }
    }

    /// A form with the platform styling every Settings page shares.
    func settingsForm<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        Form {
            content()
        }
#if os(iOS)
        .scrollDismissesKeyboard(.immediately)
#elseif os(macOS)
        .formStyle(.grouped)
#endif
    }

    /// The one-line value beside a root row's title, from state that is already loaded.
    func rootRowStatus(
        _ destination: SettingsDestination,
        loadedState: SettingsViewModel.LoadedState
    ) -> String? {
        switch destination {
        case .server:
            SettingsRowStatus.server(address: loadedState.serverURL)
        case .cloudSync:
            SettingsRowStatus.cloudSync(isEnabled: loadedState.isCloudSyncEnabled)
        case .agents:
            SettingsRowStatus.agents(
                isSignedIn: kagentAuthManager.isSignedIn,
                principalLabel: kagentAuthManager.principal?.label ?? ""
            )
        default:
            nil
        }
    }

    func settingsRootRow(_ destination: SettingsDestination, status: String? = nil) -> some View {
        Button {
            path.append(destination)
        } label: {
            settingsDestinationLabel(
                LocalizedStringKey(destination.title),
                systemImage: destination.systemImage,
                status: status
            )
        }
        .buttonStyle(.plain)
        .accessibilityValue(status ?? "")
        .popoverTip(destination == .personalization && canShowMemoryTip ? AppTips.memory : nil)
    }

    /// A row that pushes a page, for the rows of a page such as Tools, with its one-line current
    /// value when it has one.
    func settingsPushedRow(
        title: String,
        systemImage: String,
        destination: SettingsDestination,
        status: String? = nil
    ) -> some View {
        Button {
            path.append(destination)
        } label: {
            settingsDestinationLabel(LocalizedStringKey(title), systemImage: systemImage, status: status)
        }
        .buttonStyle(.plain)
        .accessibilityValue(status ?? "")
    }
}

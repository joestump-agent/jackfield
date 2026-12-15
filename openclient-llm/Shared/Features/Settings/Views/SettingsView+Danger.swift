//
//  SettingsView+Danger.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - App Data

extension SettingsView {
    var dangerSection: some View {
        Section {
            Button {
                showResetAlert = true
            } label: {
                Label(String(localized: "Reset App Data"), systemImage: "trash")
                    .foregroundStyle(.red)
            }
#if os(macOS)
            .buttonStyle(.bordered)
#else
            .buttonStyle(.plain)
#endif
            if let resetErrorMessage = currentLoadedState?.resetErrorMessage {
                Label(resetErrorMessage, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(String(localized: "App Data"))
        } footer: {
            Text(String(localized: "Deletes all local settings and credentials. iCloud data will not be affected."))
        }
    }

    var currentLoadedState: SettingsViewModel.LoadedState? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        return loadedState
    }
}

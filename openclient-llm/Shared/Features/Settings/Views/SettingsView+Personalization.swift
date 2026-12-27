//
//  SettingsView+Personalization.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import TipKit

// MARK: - Personalization

extension SettingsView {
    func personalizationSection() -> some View {
        Section {
            Button {
                isShowingUserProfile = true
            } label: {
                settingsDestinationLabel("Personal Context", systemImage: "person.text.rectangle")
            }
            .buttonStyle(.plain)

            Button {
                AppTips.memory.invalidate(reason: .actionPerformed)
                isShowingMemory = true
            } label: {
                settingsDestinationLabel("Memory", systemImage: "brain.head.profile")
            }
            .buttonStyle(.plain)

            settingsPushedRow(
                title: SettingsDestination.modelsCustomization.title,
                systemImage: SettingsDestination.modelsCustomization.systemImage,
                destination: .modelsCustomization,
                status: customizationRowStatus
            )
        } header: {
            Text(String(localized: "Personalization"))
        } footer: {
            Text(String(localized: "Configure your personal context and memory items to personalise model responses."))
        }
    }

    /// The current customization model on the Personalization row: the selected model's name, or
    /// None once the model catalog has loaded. Nil while the catalog is still loading.
    var customizationRowStatus: String? {
        guard case .loaded(let modelsLoadedState) = modelsViewModel.state else { return nil }
        return ModelsRowStatus.customization(loadedState: modelsLoadedState)
    }
}

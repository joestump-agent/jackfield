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
        } header: {
            Text(String(localized: "Personalization"))
        } footer: {
            Text(String(localized: "Configure your personal context and memory items to personalise model responses."))
        }
    }
}

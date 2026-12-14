//
//  SettingsView+AgentDebugDetails.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension SettingsView {
    func agentDebugDetailsToggle(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Toggle(isOn: Binding(
            get: { loadedState.showAgentDebugDetails },
            set: { viewModel.send(.agentDebugDetailsToggled($0)) }
        )) {
            Label(String(localized: "Show Agent Debug Details"), systemImage: "ladybug")
        }
        .accessibilityHint(
            String(localized: "Shows tool call IDs, raw arguments, and token usage for each agent round.")
        )
    }
}

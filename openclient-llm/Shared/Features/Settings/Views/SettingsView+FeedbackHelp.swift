//
//  SettingsView+FeedbackHelp.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 18/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - Support

extension SettingsView {
    var supportSection: some View {
        Section {
            Button {
                isShowingHelp = true
            } label: {
                settingsDestinationLabel("Help", systemImage: "questionmark.circle")
            }
            .buttonStyle(.plain)
        } header: {
            Text(String(localized: "Support"))
        }
    }
}

//
//  SettingsView+Kagent.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - kagent

extension SettingsView {
    func kagentSection() -> some View {
        Section {
            KagentSettingsSection()
        } header: {
            Text(String(localized: "kagent"))
        } footer: {
            Text(String(localized: """
                Sign in to browse and chat with the agents of a kagent server. \
                Credentials stay on this device.
                """))
        }
    }
}

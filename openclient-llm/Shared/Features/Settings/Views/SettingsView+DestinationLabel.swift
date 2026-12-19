//
//  SettingsView+DestinationLabel.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension SettingsView {
    func settingsDestinationLabel(
        _ title: LocalizedStringKey,
        systemImage: String,
        isExternal: Bool = false,
        status: String? = nil
    ) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            if let status {
                // Read once, as the row's accessibility value, not again as part of its label.
                Text(status)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
            Image(systemName: isExternal ? "arrow.up.right.square" : "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }
}

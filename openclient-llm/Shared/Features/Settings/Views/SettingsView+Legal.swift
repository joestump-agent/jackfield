//
//  SettingsView+Legal.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 09/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension SettingsView {
    func legalSection() -> some View {
        Section {
            if Constants.URLs.website != nil {
                webDestinationRow("Privacy Policy", .privacyPolicy, systemImage: "hand.raised")
                webDestinationRow("Terms of Use", .termsOfUse, systemImage: "doc.text")
            }
            webDestinationRow(
                "Source Code",
                .sourceCode,
                systemImage: "chevron.left.forwardslash.chevron.right"
            )
            webDestinationRow("License", .license, systemImage: "checkmark.seal")
            webDestinationRow("Original Project", .originalProject, systemImage: "arrow.triangle.branch")

            HStack {
                Text(String(localized: "Version \(appVersion) (\(appBuild))"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 5)
                Spacer()
            }
        } header: {
            Text(String(localized: "About"))
        } footer: {
            Text(String(
                localized: """
                Jackfield is a modified version of OpenClient by Arturo Carretero Calvo. \
                It is free software under the GNU AGPL v3.0 and comes with no warranty.
                """
            ))
        }
    }

    private func webDestinationRow(
        _ title: LocalizedStringKey,
        _ destination: WebDestination,
        systemImage: String
    ) -> some View {
        Button {
            presentedWebURL = destination
        } label: {
            settingsDestinationLabel(title, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }
}

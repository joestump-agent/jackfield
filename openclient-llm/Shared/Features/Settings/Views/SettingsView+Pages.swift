//
//  SettingsView+Pages.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - Pages

extension SettingsView {
    /// The page a destination pushes, holding that topic's sections.
    @ViewBuilder
    func destinationPage(_ destination: SettingsDestination) -> some View {
        if let loadedState = currentLoadedState {
            destinationPageContent(destination, loadedState: loadedState)
                .navigationTitle(destination.title)
        } else {
            ProgressView()
                .accessibilityLabel(String(localized: "Loading settings..."))
                .tint(.secondary)
                .navigationTitle(destination.title)
        }
    }

    @ViewBuilder
    private func destinationPageContent(
        _ destination: SettingsDestination,
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        switch destination {
        case .server:
            settingsForm {
                serverSection(loadedState)
                speechServerSection(loadedState)
            }
        case .cloudSync:
            settingsForm {
                cloudSyncSection(loadedState)
            }
        case .agents:
            settingsForm {
                kagentSection()
            }
        case .personalization:
            settingsForm {
                personalizationSection()
                memoryCloudSection(loadedState)
            }
        case .tools:
            toolsPage
        case .webSearch:
            settingsForm {
                webSearchSection(loadedState)
            }
        case .mcpServers:
            settingsForm {
                mcpSection(loadedState)
                personalMCPServersSection(loadedState)
            }
        case .skills:
            settingsForm {
                skillsSection(loadedState)
            }
        case .general:
            settingsForm {
                chatSection(loadedState)
            }
        case .supportAbout:
            settingsForm {
                supportSection
                legalSection()
                dangerSection
            }
        }
    }

    var toolsPage: some View {
        settingsForm {
            Section {
                Button {
                    isShowingTools = true
                } label: {
                    settingsDestinationLabel(
                        LocalizedStringKey(SettingsToolsRow.builtIn.title),
                        systemImage: SettingsToolsRow.builtIn.systemImage
                    )
                }
                .buttonStyle(.plain)

                settingsPushedRow(
                    title: SettingsToolsRow.webSearch.title,
                    systemImage: SettingsToolsRow.webSearch.systemImage,
                    destination: .webSearch
                )
                settingsPushedRow(
                    title: SettingsToolsRow.mcpServers.title,
                    systemImage: SettingsToolsRow.mcpServers.systemImage,
                    destination: .mcpServers
                )
            } footer: {
                Text(String(localized: "Manage the built-in tools Jackfield makes available to the assistant."))
            }
        }
    }
}

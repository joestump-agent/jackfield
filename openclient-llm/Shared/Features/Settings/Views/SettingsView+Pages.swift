//
//  SettingsView+Pages.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

// MARK: - Pages

extension SettingsView {
    /// The page a destination pushes, holding that topic's sections.
    @ViewBuilder
    func destinationPage(_ destination: SettingsDestination) -> some View {
        modelsCatalogObservation(
            destinationPageBody(destination),
            observesCatalog: destination.isModelsPage
                || destination == .personalization
                || destination == .modelsCustomization
        )
    }

    @ViewBuilder
    private func destinationPageBody(_ destination: SettingsDestination) -> some View {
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

    /// The sections each destination pushes.
    @ViewBuilder
    private func destinationPageContent(
        _ destination: SettingsDestination,
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        switch destination {
        case .models, .modelsChat, .modelsImages, .modelsSpeech, .modelsCustomization:
            modelsDestinationPage(destination, settingsLoadedState: loadedState)
        case .server, .cloudSync, .agents, .personalization:
            serverAndPersonalizationSections(destination, loadedState: loadedState)
        case .tools, .webSearch, .mcpServers, .skills:
            toolsSections(destination, loadedState: loadedState)
        default:
            generalAndSupportSections(destination, settingsLoadedState: loadedState)
        }
    }

    @ViewBuilder
    private func serverAndPersonalizationSections(
        _ destination: SettingsDestination,
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        switch destination {
        case .server:
            settingsForm {
                serverSection(loadedState)
            }
        case .cloudSync:
            settingsForm {
                cloudSyncSection(loadedState)
            }
        case .agents:
            A2AServersView()
        default:
            settingsForm {
                personalizationSection()
                memoryCloudSection(loadedState)
            }
        }
    }

    @ViewBuilder
    private func toolsSections(
        _ destination: SettingsDestination,
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        switch destination {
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
        default:
            settingsForm {
                skillsSection(loadedState)
            }
        }
    }

    @ViewBuilder
    private func generalAndSupportSections(
        _ destination: SettingsDestination,
        settingsLoadedState loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        switch destination {
        case .general:
            settingsForm {
                chatSection(loadedState)
            }
#if DEBUG
        case .a2uiSamples:
            A2UISamplesView()
#endif
        default:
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

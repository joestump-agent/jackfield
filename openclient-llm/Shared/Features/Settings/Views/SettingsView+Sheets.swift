//
//  SettingsView+Sheets.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - Sheets

extension SettingsView {
    /// The sheets of Settings. They hang off the navigation stack, so each opens from any page.
    func settingsSheets<Content: View>(_ content: Content) -> some View {
        settingsEditorSheets(
            content
                .sheet(item: $presentedWebURL) { destination in
                    if let url = destination.url {
                        WebContentView(title: destination.title, url: url)
                    }
                }
                .sheet(isPresented: $isShowingUserProfile) {
                    UserProfileView()
#if os(macOS)
                        .frame(width: 700, height: 500)
#endif
                }
                .sheet(isPresented: $isShowingMemory) {
                    MemoryView()
#if os(macOS)
                        .frame(width: 700, height: 500)
#endif
                }
                .sheet(isPresented: $isShowingCloudData) {
                    cloudDataSheet
#if os(macOS)
                        .frame(width: 700, height: 500)
#endif
                }
                .sheet(isPresented: $isShowingTools) {
                    ToolsView()
#if os(macOS)
                        .frame(width: 700, height: 600)
#endif
                }
        )
    }

    /// The model and server editors, which are sheets because they have Save and Cancel, and Help.
    func settingsEditorSheets<Content: View>(_ content: Content) -> some View {
        settingsMCPSheets(
            content
                .sheet(isPresented: $isShowingModelParameters) {
                    if let loadedState = currentLoadedState {
                        ChatModelParametersView(
                            configuration: loadedState.modelConfiguration,
                            isGlobal: true,
                            onSave: { viewModel.send(.modelConfigurationChanged($0)) },
                            isPresented: $isShowingModelParameters
                        )
                    }
                }
                .sheet(isPresented: $isShowingAdvancedServerSettings, onDismiss: {
                    viewModel.send(.advancedServerSettingsCancelled)
                }, content: {
                    if let headers = currentLoadedState?.customHeaderDraft {
                        ServerAdvancedSettingsView(
                            headers: headers,
                            chatIDHeaderName: currentLoadedState?.chatIDHeaderNameDraft,
                            onEvent: { viewModel.send($0) },
                            isPresented: $isShowingAdvancedServerSettings
                        )
                    }
                })
                .sheet(isPresented: $isShowingHelp) {
                    HelpView()
#if os(macOS)
                        .frame(width: 700, height: 500)
#endif
                }
        )
    }

    func settingsMCPSheets<Content: View>(_ content: Content) -> some View {
        settingsSkillSheets(
            content
                .sheet(item: $mcpServerSheet) { server in
                    if let loadedState = currentLoadedState {
                        mcpToolSheet(server: server, loadedState: loadedState)
#if os(macOS)
                            .frame(width: 700, height: 500)
#endif
                    }
                }
                .sheet(isPresented: Binding(
                    get: {
                        guard case .loaded(let loadedState) = viewModel.state else { return false }
                        return loadedState.personalMCPServerDraft != nil
                    },
                    set: { newValue in
                        if !newValue {
                            viewModel.send(.personalMCPServerEditorCancelled)
                        }
                    }
                )) {
                    personalMCPServerEditorContent
                }
        )
    }

    func settingsSkillSheets<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $isShowingSkills) {
                if let loadedState = currentLoadedState {
                    skillsSheet(loadedState)
#if os(macOS)
                        .frame(width: 700, height: 500)
#endif
                }
            }
            .sheet(isPresented: $isShowingSkillHub, onDismiss: { viewModel.send(.skillHubDetailDismissed) }, content: {
                if let loadedState = currentLoadedState {
                    skillHubSheet(loadedState)
#if os(macOS)
                        .frame(width: 700, height: 600)
#endif
                }
            })
    }
}

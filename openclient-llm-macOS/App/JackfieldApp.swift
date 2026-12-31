//
//  JackfieldApp.swift
//  openclient-llm-macOS
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

@main
struct JackfieldApp: App {
    // MARK: - Properties

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var settingsDestinationRequest = SettingsDestinationRequest.shared

    // MARK: - Init

    init() {
        PerformanceSignpost.begin(.launch)
        AppTips.configure()
        SettingsManager().removeLegacyKagentData()
        A2AAgentStore.shared.refreshAgents()
    }

    // MARK: - View

    var body: some Scene {
        Window(String(localized: "Jackfield"), id: "main") {
            MainWindowContent(appDelegate: appDelegate)
        }
        .defaultSize(width: 800, height: 600)
        .commands {
            AppCommands()
        }
        // A window, not the Settings scene: a Settings scene draws the pushed pages' toolbar
        // items as preference tabs, and the hub, a NavigationStack of Lists, has no ideal size
        // of its own, so it needs the frame.
        Window(String(localized: "Settings"), id: SettingsWindow.id) {
            SettingsView(requestedDestination: $settingsDestinationRequest.requestedDestination)
                .frame(minWidth: 600, idealWidth: 720, minHeight: 500, idealHeight: 640)
        }
        .defaultSize(width: 720, height: 640)
        .windowResizability(.contentMinSize)
    }
}

// MARK: - MainWindowContent

private struct MainWindowContent: View {
    @Environment(\.openWindow) private var openWindow

    let appDelegate: AppDelegate

    var body: some View {
        LaunchView()
            .frame(minWidth: 800, minHeight: 600)
            .onAppear {
                appDelegate.setOpenMainWindowAction {
                    openWindow(id: "main")
                }
            }
            .onOpenURL { url in
                URLSchemeManager.shared.receive(url)
            }
    }
}

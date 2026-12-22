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

    // MARK: - Init

    init() {
        AppTips.configure()
        SettingsManager().removeLegacyKagentData()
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
        Settings {
            // The hub is a NavigationStack of Lists, which has no ideal size of its own, so
            // without a frame the Settings window collapses to its title bar.
            SettingsView()
                .frame(minWidth: 600, idealWidth: 720, minHeight: 500, idealHeight: 640)
        }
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

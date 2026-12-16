//
//  SettingsDestination.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// A page that the Settings root list pushes.
nonisolated enum SettingsDestination: Hashable, CaseIterable {
    case server
    case cloudSync
    case agents
    case personalization
    case tools
    case webSearch
    case mcpServers
    case skills
    case general
    case supportAbout

    // MARK: - Properties

    var title: String {
        switch self {
        case .server: String(localized: "Server")
        case .cloudSync: String(localized: "iCloud Sync")
        case .agents: String(localized: "Agents")
        case .personalization: String(localized: "Personalization")
        case .tools: String(localized: "Tools")
        case .webSearch: String(localized: "Web Search")
        case .mcpServers: String(localized: "MCP Servers")
        case .skills: String(localized: "Skills")
        case .general: String(localized: "General")
        case .supportAbout: String(localized: "Support & About")
        }
    }

    var systemImage: String {
        switch self {
        case .server: "server.rack"
        case .cloudSync: "icloud"
        case .agents: "person.2"
        case .personalization: "wand.and.stars"
        case .tools: "wrench.and.screwdriver"
        case .webSearch: "magnifyingglass"
        case .mcpServers: "puzzlepiece.extension"
        case .skills: "sparkles"
        case .general: "switch.2"
        case .supportAbout: "questionmark.circle"
        }
    }

    /// The rows of the root list, one array per group and in display order. The App Icon section
    /// is not a destination; it comes first, on iOS and iPadOS only.
    static var rootGroups: [[SettingsDestination]] {
        [
            [.server, .cloudSync],
            [.agents, .personalization, .tools, .skills],
            [.general, .supportAbout]
        ]
    }
}

/// The rows of the Tools page. Built-In is a sheet, so it is not a destination.
nonisolated enum SettingsToolsRow: CaseIterable {
    case builtIn
    case webSearch
    case mcpServers

    // MARK: - Properties

    var title: String {
        switch self {
        case .builtIn: String(localized: "Built-In")
        case .webSearch: SettingsDestination.webSearch.title
        case .mcpServers: SettingsDestination.mcpServers.title
        }
    }

    var systemImage: String {
        switch self {
        case .builtIn: "hammer"
        case .webSearch: SettingsDestination.webSearch.systemImage
        case .mcpServers: SettingsDestination.mcpServers.systemImage
        }
    }
}

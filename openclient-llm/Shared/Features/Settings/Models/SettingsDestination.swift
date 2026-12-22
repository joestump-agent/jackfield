//
//  SettingsDestination.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// A page that the Settings root list pushes.
nonisolated enum SettingsDestination: Hashable, CaseIterable {
    case server
    case cloudSync
    case models
    case modelsChat
    case modelsImages
    case modelsSpeech
    case modelsCustomization
    case agents
    case personalization
    case tools
    case webSearch
    case mcpServers
    case skills
    case general
    case supportAbout
#if DEBUG
    case a2uiSamples
#endif

    // MARK: - Properties

    var title: String {
        switch self {
        case .server: String(localized: "Server")
        case .cloudSync: String(localized: "iCloud Sync")
        case .models: String(localized: "Models")
        case .modelsChat: SettingsModelsRow.chat.title
        case .modelsImages: SettingsModelsRow.images.title
        case .modelsSpeech: SettingsModelsRow.speech.title
        case .modelsCustomization: SettingsModelsRow.customization.title
        case .agents: String(localized: "Agents")
        case .personalization: String(localized: "Personalization")
        case .tools: String(localized: "Tools")
        case .webSearch: String(localized: "Web Search")
        case .mcpServers: String(localized: "MCP Servers")
        case .skills: String(localized: "Skills")
        case .general: String(localized: "General")
        case .supportAbout: String(localized: "Support & About")
#if DEBUG
        case .a2uiSamples: String(localized: "A2UI Samples")
#endif
        }
    }

    var systemImage: String {
        switch self {
        case .server: "server.rack"
        case .cloudSync: "icloud"
        case .models: "brain.head.profile"
        case .modelsChat: SettingsModelsRow.chat.systemImage
        case .modelsImages: SettingsModelsRow.images.systemImage
        case .modelsSpeech: SettingsModelsRow.speech.systemImage
        case .modelsCustomization: SettingsModelsRow.customization.systemImage
        case .agents: "cpu"
        case .personalization: "wand.and.stars"
        case .tools: "wrench.and.screwdriver"
        case .webSearch: "magnifyingglass"
        case .mcpServers: "puzzlepiece.extension"
        case .skills: "sparkles"
        case .general: "switch.2"
        case .supportAbout: "questionmark.circle"
#if DEBUG
        case .a2uiSamples: "sparkles.rectangle.stack"
#endif
        }
    }

    /// The rows of the root list, one array per group and in display order. The App Icon section
    /// is not a destination; it comes first, on iOS and iPadOS only.
    static var rootGroups: [[SettingsDestination]] {
#if DEBUG
        [
            [.server, .cloudSync],
            [.models, .agents, .personalization, .tools, .skills],
            [.general, .supportAbout, .a2uiSamples]
        ]
#else
        [
            [.server, .cloudSync],
            [.models, .agents, .personalization, .tools, .skills],
            [.general, .supportAbout]
        ]
#endif
    }

    /// Whether the destination is the Models page or one of the pages it pushes, which share
    /// one model catalog.
    var isModelsPage: Bool {
        switch self {
        case .models, .modelsChat, .modelsImages, .modelsSpeech, .modelsCustomization: true
        default: false
        }
    }
}

/// The rows of the Models page. Each pushes a page and shows the current choice.
nonisolated enum SettingsModelsRow: CaseIterable {
    case chat
    case images
    case speech
    case customization

    // MARK: - Properties

    var title: String {
        switch self {
        case .chat: String(localized: "Chat")
        case .images: String(localized: "Images")
        case .speech: String(localized: "Speech")
        case .customization: String(localized: "Customization")
        }
    }

    var systemImage: String {
        switch self {
        case .chat: "text.bubble"
        case .images: "photo.on.rectangle"
        case .speech: "waveform"
        case .customization: "wand.and.stars"
        }
    }

    var destination: SettingsDestination {
        switch self {
        case .chat: .modelsChat
        case .images: .modelsImages
        case .speech: .modelsSpeech
        case .customization: .modelsCustomization
        }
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

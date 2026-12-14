//
//  AppIcon.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 26/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Modifications copyright © 2026 Joe Stump.
//

import Foundation

enum AppIcon: String, CaseIterable, Identifiable {
    case defaultIcon = "Default"
    case midnight = "Midnight"
    case mono = "Mono"
    case ocean = "Ocean"
    case terminal = "Terminal"

    var id: Self { self }

    var alternateIconName: String? {
        self == .defaultIcon ? nil : rawValue
    }

    var localizedName: String {
        switch self {
        case .defaultIcon:
            String(localized: "Default")
        case .midnight:
            String(localized: "Midnight")
        case .mono:
            String(localized: "Mono")
        case .ocean:
            String(localized: "Ocean")
        case .terminal:
            String(localized: "Terminal")
        }
    }

    init(alternateIconName: String?) {
        guard let alternateIconName, let icon = Self(rawValue: alternateIconName) else {
            self = .defaultIcon
            return
        }
        self = icon
    }
}

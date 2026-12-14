//
//  SettingsView+WebDestination.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - WebDestination

extension SettingsView {
    enum WebDestination: Identifiable {
        case privacyPolicy
        case termsOfUse
        case sourceCode
        case license
        case originalProject

        // MARK: - Properties

        var id: String {
            switch self {
            case .privacyPolicy: "privacy"
            case .termsOfUse: "terms"
            case .sourceCode: "source"
            case .license: "license"
            case .originalProject: "original"
            }
        }

        var title: String {
            switch self {
            case .privacyPolicy: String(localized: "Privacy Policy")
            case .termsOfUse: String(localized: "Terms of Use")
            case .sourceCode: String(localized: "Source Code")
            case .license: String(localized: "License")
            case .originalProject: String(localized: "Original Project")
            }
        }

        var url: URL? {
            switch self {
            case .privacyPolicy:
                Constants.URLs.privacyPolicy
            case .termsOfUse:
                Constants.URLs.termsOfUse
            case .sourceCode:
                Constants.URLs.sourceCode
            case .license:
                Constants.URLs.license
            case .originalProject:
                Constants.URLs.originalProject
            }
        }
    }
}

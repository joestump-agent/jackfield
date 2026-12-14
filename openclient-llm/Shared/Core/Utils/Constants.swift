//
//  Constants.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

enum Constants {
    // MARK: - App

    enum App {
#if os(macOS) && MACOS_DMG
        static let isMacOSDMG = true
#else
        static let isMacOSDMG = false
#endif
    }

    // MARK: - URLs

    enum URLs {
        private static let supportedLegalLanguages: Set<String> = [
            "de",
            "el",
            "en",
            "es",
            "fr",
            "ja",
            "it",
            "nl",
            "pt",
            "sv"
        ]

        private static var legalLanguageCode: String {
            let code = Locale.current.language.languageCode?.identifier ?? "en"
            return supportedLegalLanguages.contains(code) ? code : "en"
        }

        static var termsOfUse: URL? {
            website?.appending(path: "legal/terms-app-\(legalLanguageCode).html")
        }

        static var privacyPolicy: URL? {
            website?.appending(path: "legal/privacy-app-\(legalLanguageCode).html")
        }

        /// Root of the hosted `docs/` site. Settings hides the legal pages while this is `nil`.
        static let website = URL(string: "https://joestump-agent.github.io/jackfield/")
        static let sourceCode = URL(string: "https://github.com/joestump-agent/jackfield")
        static let license = URL(string: "https://github.com/joestump-agent/jackfield/blob/main/LICENSE")
        static let originalProject = URL(string: "https://github.com/artcc/openclient-llm")
        static let serverUrl = "http://localhost:4000"
    }
}

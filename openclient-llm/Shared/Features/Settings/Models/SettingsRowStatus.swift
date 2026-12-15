//
//  SettingsRowStatus.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The one-line value a Settings root row shows beside its title, from state that is already loaded.
nonisolated enum SettingsRowStatus {
    // MARK: - Row status

    /// The host of the server address. An address that is not a URL is shown as typed.
    static func server(address: String) -> String {
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else { return String(localized: "Not Configured") }
        if let url = URL(string: trimmedAddress), let host = url.host, !host.isEmpty {
            if let port = url.port {
                return "\(host):\(port)"
            }
            return host
        }
        return trimmedAddress
    }

    static func cloudSync(isEnabled: Bool) -> String {
        isEnabled ? String(localized: "On") : String(localized: "Off")
    }

    static func agents(isSignedIn: Bool, principalLabel: String) -> String {
        guard isSignedIn else { return String(localized: "Not Signed In") }
        return principalLabel.isEmpty ? String(localized: "Unknown user") : principalLabel
    }
}

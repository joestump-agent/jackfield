//
//  SettingsManager+DesktopCoding.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension SettingsManager {
    /// The folder coding tools may act in. Only its path is stored; the folder itself is never read here.
    func getDesktopCodingWorkspacePath() -> String? {
        defaults.string(forKey: Keys.desktopCodingWorkspacePath)
    }

    func setDesktopCodingWorkspacePath(_ path: String?) {
        let normalized = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = normalized?.isEmpty == true ? nil : normalized
        guard getDesktopCodingWorkspacePath() != value else { return }
        if let value {
            defaults.set(value, forKey: Keys.desktopCodingWorkspacePath)
        } else {
            defaults.removeObject(forKey: Keys.desktopCodingWorkspacePath)
        }
        NotificationCenter.default.post(name: .builtInToolSettingsDidChange, object: nil)
    }
}

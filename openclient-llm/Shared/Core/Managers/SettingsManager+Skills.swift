//
//  SettingsManager+Skills.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension SettingsManager {
    /// Enabled skill IDs are only honored while they were saved under the current MCP
    /// authorization scope, so switching servers or rotating credentials starts clean.
    func getEnabledSkillIds() -> [String] {
        guard let storedScope = defaults.string(forKey: Keys.enabledSkillScope) else {
            // Records written before scope tracking predate the current server configuration.
            return defaults.stringArray(forKey: Keys.enabledSkillIds) ?? []
        }
        guard storedScope == getMCPAuthorizationScope() else { return [] }
        return defaults.stringArray(forKey: Keys.enabledSkillIds) ?? []
    }

    func setEnabledSkillIds(_ ids: [String]) {
        let scope = getMCPAuthorizationScope()
        let storedScope = defaults.string(forKey: Keys.enabledSkillScope)
        let storedIds = defaults.stringArray(forKey: Keys.enabledSkillIds) ?? []
        guard storedScope == scope, Set(storedIds) == Set(ids) else {
            defaults.set(ids.sorted(), forKey: Keys.enabledSkillIds)
            defaults.set(scope, forKey: Keys.enabledSkillScope)
            NotificationCenter.default.post(name: .skillSettingsDidChange, object: nil)
            return
        }
    }
}

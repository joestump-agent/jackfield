//
//  SettingsManager+LegacyKagent.swift
//  openclient-llm
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension SettingsManager {
    /// Deletes what the removed kagent sign-in stored: the Keychain item holding its access and
    /// refresh tokens, and its server and OAuth settings. Agents moved to A2A without anything
    /// reading or deleting them, so a signed-in device kept a live refresh token it could no
    /// longer use or revoke.
    ///
    /// Runs at every launch rather than once behind a marker: the Keychain refuses the delete
    /// while the device is locked before its first unlock, and a marker set then would leave the
    /// tokens behind for good. When there is nothing left it is one Keychain call.
    func removeLegacyKagentData() {
        keychainManager.deleteLegacyKagentCredentials()
        Keys.legacyKagentDefaults.forEach(defaults.removeObject(forKey:))
    }
}

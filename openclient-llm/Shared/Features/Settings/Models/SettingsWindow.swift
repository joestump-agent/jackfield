//
//  SettingsWindow.swift
//  openclient-llm
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Settings Window
//
// On macOS, Settings is an ordinary window scene rather than the system Settings scene. A
// Settings scene lays toolbar items out as centered preference tabs and ignores toolbar
// styles, which turned the pushed pages' Back and Refresh buttons into tall capsules. The
// app's window scene, the Settings menu command and the gear all open it by this id.
//
// @joestump 12/22/2026 - Added when Settings moved from the Settings scene to a window.

#if os(macOS)
nonisolated enum SettingsWindow {
    /// The id of the macOS Settings window scene.
    static let id = "settings"
}
#endif

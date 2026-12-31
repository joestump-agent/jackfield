//
//  AppDataLocation.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/30/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Where the app's stores keep their data when they are not given a place of their own.
///
/// This is the user's library, unless the app runs with the seeded library of a performance
/// measurement. A new store that defaults to the documents directory, the standard user defaults,
/// or the app's Keychain service must take the default from here, or a seeded run reaches the
/// user's data. See `specs/performance.instructions.md`.
nonisolated enum AppDataLocation {
    /// Whether the app runs with the seeded library. Such a run writes nothing outside the seeded
    /// profile: no iCloud, widgets, Spotlight, or shared scheduled tasks.
    static var isSeeded: Bool {
#if DEBUG || SEEDED_LIBRARY
        SeededLibrary.isActive
#else
        false
#endif
    }

    static var documentsURL: URL {
#if DEBUG || SEEDED_LIBRARY
        if SeededLibrary.isActive { return SeededLibrary.documentsURL }
#endif
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var defaults: UserDefaults {
#if DEBUG || SEEDED_LIBRARY
        if SeededLibrary.isActive { return SeededLibrary.defaults }
#endif
        return .standard
    }

    static var keychainService: String {
#if DEBUG || SEEDED_LIBRARY
        if SeededLibrary.isActive { return SeededLibrary.keychainService }
#endif
        return "wtf.stump.jackfield"
    }

    /// The tools a seeded run discovers instead of asking a server, `nil` in every other run.
    static var seededMCPDiscovery: MCPDiscoveryResult? {
#if DEBUG || SEEDED_LIBRARY
        if SeededLibrary.isActive { return SeededLibrary.mcpDiscovery }
#endif
        return nil
    }
}

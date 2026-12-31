//
//  SeededLibrary.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/30/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

#if DEBUG || SEEDED_LIBRARY

import Foundation

/// A large made-up library for performance measurements, in a profile of its own.
///
/// Compiled into Debug builds and into a profiling build that sets `SEEDED_LIBRARY`, never into a
/// normal Release build. It runs only when the launch argument is passed, and that choice is not
/// stored: the next launch without the argument opens the user's library again.
nonisolated enum SeededLibrary {
    // MARK: - Properties

    static let launchArgument = "-seededLibrary"
    /// Writes the seeded files again. Settings and credentials of the seeded profile stay.
    static let resetArgument = "-resetSeededLibrary"
    static let keychainService = "wtf.stump.jackfield.seeded"
    static let defaultsSuiteName = "wtf.stump.jackfield.seeded"

    /// `SettingsManager.Keys.isOnboardingCompleted`, which only the main actor can read.
    static let onboardingKey = "isOnboardingCompleted"

    static let isActive = ProcessInfo.processInfo.arguments.contains(launchArgument)

    /// The seeded profile's documents directory, written on first use.
    static let documentsURL: URL = {
        let directory = URL.applicationSupportDirectory
            .appending(path: "SeededLibrary/v\(SeededLibraryContent.version)", directoryHint: .isDirectory)
        do {
            if ProcessInfo.processInfo.arguments.contains(resetArgument) {
                try? FileManager.default.removeItem(at: directory)
            }
            try prepare(at: directory, content: SeededLibraryContent())
        } catch {
            // Falling back to the documents directory would show and change the user's library.
            preconditionFailure("The seeded library could not be written: \(error)")
        }
        return directory
    }()

    static var defaults: UserDefaults {
        guard completesOnboarding, let defaults = UserDefaults(suiteName: defaultsSuiteName) else {
            preconditionFailure("The seeded library has no user defaults")
        }
        return defaults
    }

    static let mcpDiscovery = SeededLibraryContent().mcpDiscovery()

    /// Launch erases a profile whose onboarding is unfinished. Runs once per launch, so erasing the
    /// seeded profile from the app still returns to onboarding.
    private static let completesOnboarding: Bool = {
        guard let defaults = UserDefaults(suiteName: defaultsSuiteName) else { return false }
        defaults.set(true, forKey: onboardingKey)
        return true
    }()

    // MARK: - Public

    /// Writes `content` to `directory` unless it is already there. The files are written beside it
    /// and moved into place, so an interrupted run never leaves half a library behind.
    static func prepare(at directory: URL, content: SeededLibraryContent) throws {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: directory.path) else { return }
        let partial = directory.appendingPathExtension("partial")
        try? fileManager.removeItem(at: partial)
        try content.write(to: partial)
        try fileManager.moveItem(at: partial, to: directory)
    }
}

#endif

//
//  DesktopWorkspaceStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The folder each saved chat attached for coding tools, by conversation ID, on this Mac only. The
/// paths never enter a `Conversation`, a backup, or iCloud Sync: a path on one Mac means nothing on
/// another device. Private Chat keeps its attached folder in memory and never reaches this store.
/// `UserDefaults` is thread-safe, so the store is `Sendable` by hand.
nonisolated struct DesktopWorkspaceStore: @unchecked Sendable {
    static let shared = DesktopWorkspaceStore()
    static let defaultsKey = "desktopCodingWorkspacePaths"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppDataLocation.defaults) {
        self.defaults = defaults
    }

    func workspacePath(for conversationID: UUID) -> String? {
        paths()[conversationID.uuidString]
    }

    func setWorkspacePath(_ path: String?, for conversationID: UUID) {
        var paths = self.paths()
        let normalized = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = normalized?.isEmpty == true ? nil : normalized
        guard paths[conversationID.uuidString] != value else { return }
        paths[conversationID.uuidString] = value
        if paths.isEmpty {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults.set(paths, forKey: Self.defaultsKey)
        }
    }

    func removeAll() {
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private func paths() -> [String: String] {
        defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }
}

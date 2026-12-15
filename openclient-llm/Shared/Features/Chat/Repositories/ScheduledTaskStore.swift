//
//  ScheduledTaskStore.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

enum ScheduledTaskStoreError: LocalizedError {
    case unreadableSchedule

    var errorDescription: String? {
        String(localized: "The scheduled tasks file could not be read.")
    }
}

/// Local schedule store shared by the cron tools and the in-app scheduler.
///
/// One process-wide instance (`shared`) owns the file so read-modify-write cycles never race.
/// The app and its extensions reach the same file through the App Group container.
actor ScheduledTaskStore {
    static let shared = ScheduledTaskStore()

    static let fileName = "ScheduledTasks.json"
    nonisolated static let maximumTasks = 100

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: ShareExtensionStore.groupIdentifier
        ) {
            self.fileURL = container.appendingPathComponent(Self.fileName)
        } else {
            self.fileURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(Self.fileName)
        }
    }

    func tasks() throws -> [ScheduledTask] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            return try JSONDecoder().decode([ScheduledTask].self, from: Data(contentsOf: fileURL))
        } catch {
            LogManager.error("ScheduledTaskStore decode failed: \(error)")
            throw ScheduledTaskStoreError.unreadableSchedule
        }
    }

    func task(id: UUID) throws -> ScheduledTask? {
        try tasks().first { $0.id == id }
    }

    func save(_ task: ScheduledTask) throws {
        var all = try tasks()
        if let index = all.firstIndex(where: { $0.id == task.id }) {
            all[index] = task
        } else {
            all.append(task)
        }
        try persist(all)
    }

    func delete(id: UUID) throws -> Bool {
        var all = try tasks()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return false }
        all.remove(at: index)
        try persist(all)
        return true
    }

    func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }

    private func persist(_ tasks: [ScheduledTask]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(tasks).write(to: fileURL, options: .atomic)
    }
}

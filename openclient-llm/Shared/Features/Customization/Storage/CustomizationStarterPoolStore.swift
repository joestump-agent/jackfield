//
//  CustomizationStarterPoolStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization Starter Pool Store
//
// Thread-safe local persistence and in-memory cache for per-context starter pools.
// Persisted to CustomizationStarterPools.json beside the conversation files, outside
// CloudSync and backup contracts. Enforces deduplication, candidate validation, and
// icon fallbacks. Drops any pool with fewer than four usable candidates.
//
// @joestump 12/22/2026 - Added for issue #260 session starters caching.

protocol CustomizationStarterPoolStoreProtocol: Sendable {
    func pool(for context: CustomizationStarterContext) -> CustomizationStarterPoolRecord?
    func allPools() -> [CustomizationStarterPoolRecord]
    func savePool(
        for context: CustomizationStarterContext,
        starters: [CustomizationStarter],
        generatedAt: Date
    ) throws
    func removePool(for context: CustomizationStarterContext) throws
    func removeAllPools() throws
}

final class CustomizationStarterPoolStore: CustomizationStarterPoolStoreProtocol, Sendable {
    // MARK: - Properties

    static let shared = CustomizationStarterPoolStore()

    private let fileManager: FileManager
    private let documentsURL: URL
    private let fileURL: URL
    private let cache: LockedBox<[String: CustomizationStarterPoolRecord]?>

    // MARK: - Init

    init(
        fileManager: FileManager = .default,
        baseDirectory: URL? = nil
    ) {
        self.fileManager = fileManager
        let documentsURL = baseDirectory ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.documentsURL = documentsURL
        self.fileURL = documentsURL.appendingPathComponent(CustomizationStarterPoolRecord.fileName)
        self.cache = LockedBox(nil)
    }

    // MARK: - Public

    func pool(for context: CustomizationStarterContext) -> CustomizationStarterPoolRecord? {
        ensureLoaded()
        return cache.withValue { $0?[context.key] }
    }

    func allPools() -> [CustomizationStarterPoolRecord] {
        ensureLoaded()
        return cache.withValue {
            guard let dict = $0 else { return [] }
            return dict.values.sorted { $0.contextKey < $1.contextKey }
        }
    }

    func savePool(
        for context: CustomizationStarterContext,
        starters: [CustomizationStarter],
        generatedAt: Date
    ) throws {
        var seenTexts = Set<String>()
        let validatedStarters = starters.compactMap { candidate -> CustomizationStarter? in
            let text = CustomizationJSON.singleLine(candidate.text)
            guard CustomizationJSON.withinCharacterLimit(text, limit: CustomizationPrompt.starterCharacterLimit) else {
                return nil
            }
            guard seenTexts.insert(text.lowercased()).inserted else { return nil }
            let candidateIcon = candidate.icon.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let icon = CustomizationPrompt.starterIconAllowlist.first { $0.lowercased() == candidateIcon }
                ?? CustomizationPrompt.defaultStarterIcon
            return CustomizationStarter(icon: icon, text: text)
        }

        guard validatedStarters.count >= 4 else {
            return
        }

        ensureLoaded()
        let newRecord = CustomizationStarterPoolRecord(
            context: context,
            generatedAt: generatedAt,
            starters: validatedStarters
        )

        let updatedPools: [CustomizationStarterPoolRecord] = cache.withValue { dict in
            var current = dict ?? [:]
            current[context.key] = newRecord
            dict = current
            return current.values.sorted { $0.contextKey < $1.contextKey }
        }

        try writeToDisk(updatedPools)
    }

    func removePool(for context: CustomizationStarterContext) throws {
        ensureLoaded()
        let updatedPools: [CustomizationStarterPoolRecord] = cache.withValue { dict in
            var current = dict ?? [:]
            current.removeValue(forKey: context.key)
            dict = current
            return current.values.sorted { $0.contextKey < $1.contextKey }
        }
        try writeToDisk(updatedPools)
    }

    func removeAllPools() throws {
        cache.withValue { dict in
            dict = [:]
        }
        try removeLocalFileIfPresent(fileURL)
    }

    // MARK: - Private

    private func ensureLoaded() {
        cache.withValue { dict in
            guard dict == nil else { return }
            dict = (try? readFromDisk()) ?? [:]
        }
    }

    private func makeEncoder() -> JSONEncoder {
        SyncJSONCoding.makeEncoder()
    }

    private func makeDecoder() -> JSONDecoder {
        SyncJSONCoding.makeDecoder()
    }

    private func readFromDisk() throws -> [String: CustomizationStarterPoolRecord] {
        guard fileManager.fileExists(atPath: fileURL.path) else { return [:] }
        let data = try Data(contentsOf: fileURL)
        let records = try makeDecoder().decode([CustomizationStarterPoolRecord].self, from: data)
        var dict: [String: CustomizationStarterPoolRecord] = [:]
        for record in records {
            var seenTexts = Set<String>()
            let validatedStarters = record.starters.compactMap { candidate -> CustomizationStarter? in
                let text = CustomizationJSON.singleLine(candidate.text)
                guard CustomizationJSON.withinCharacterLimit(
                    text,
                    limit: CustomizationPrompt.starterCharacterLimit
                ) else {
                    return nil
                }
                guard seenTexts.insert(text.lowercased()).inserted else { return nil }
                let candidateIcon = candidate.icon.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let icon = CustomizationPrompt.starterIconAllowlist.first { $0.lowercased() == candidateIcon }
                    ?? CustomizationPrompt.defaultStarterIcon
                return CustomizationStarter(icon: icon, text: text)
            }
            guard validatedStarters.count >= 4 else { continue }
            dict[record.contextKey] = CustomizationStarterPoolRecord(
                contextKey: record.contextKey,
                generatedAt: record.generatedAt,
                starters: validatedStarters
            )
        }
        return dict
    }

    private func writeToDisk(_ records: [CustomizationStarterPoolRecord]) throws {
        let sorted = records.sorted { $0.contextKey < $1.contextKey }
        guard !sorted.isEmpty else {
            try removeLocalFileIfPresent(fileURL)
            return
        }
        let data = try makeEncoder().encode(sorted)
        try writeIfChanged(data, to: fileURL)
        guard try Data(contentsOf: fileURL) == data else {
            throw CloudSyncError.invalidConversationData
        }
    }

    private func writeIfChanged(_ data: Data, to url: URL) throws {
        if let existing = try? Data(contentsOf: url), existing == data { return }
        try ensureDirectoryExists()
        try data.write(to: url, options: .atomic)
    }

    private func removeLocalFileIfPresent(_ url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private func ensureDirectoryExists() throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        guard !fileManager.fileExists(atPath: directoryURL.path) else { return }
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }
}

//
//  MemoryManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 16/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated struct MemoryCloudSyncSnapshot: Sendable {
    let session: CloudSyncSession
    let items: [MemoryItem]?
    let deletionMarkers: [CloudDeletionMarker]
    let memoryData: Data?
    let deletionMarkerData: Data?
    var purgeMarker: CloudPurgeMarker?

    init(
        session: CloudSyncSession,
        items: [MemoryItem]?,
        deletionMarkers: [CloudDeletionMarker],
        memoryData: Data?,
        deletionMarkerData: Data?,
        purgeMarker: CloudPurgeMarker? = nil
    ) {
        self.session = session
        self.items = items
        self.deletionMarkers = deletionMarkers
        self.memoryData = memoryData
        self.deletionMarkerData = deletionMarkerData
        self.purgeMarker = purgeMarker
    }
}

protocol MemoryManagerProtocol: Sendable {
    func getItems() -> [MemoryItem]
    func synchronize() async throws
    func add(_ item: MemoryItem) async throws
    func update(_ item: MemoryItem) async throws
    func delete(id: UUID) async throws
    func deleteSynchronized(id: UUID) async throws
    func deleteAll() async throws
    func deleteLocalData() throws
    func purgeLocalData(through marker: CloudPurgeMarker) throws
    func validateLocalReset() throws
}

/// Manages the persistent memory list with optional iCloud sync.
///
/// Local and cloud records are reconciled by ID and revision when iCloud sync is enabled.
///
/// Safety: FileManager operations are thread-safe for different paths. Cloud operations are async.
final class MemoryManager: MemoryManagerProtocol, @unchecked Sendable {
    // MARK: - Properties

    enum Keys {
        static let legacyItems = "memory_items"
    }

    static let fileName = "Memory.json"
    static let deletionFileName = "MemoryTombstones.json"
    static let recoveryFileName = "MemoryRecovery.json"

    /// Notification posted when iCloud pushes an external memory change.
    nonisolated static let memoryDidChangeExternallyNotification = Notification.Name(
        "MemoryManager.memoryDidChangeExternally"
    )

    let settingsManager: SettingsManagerProtocol
    let cloudSyncManager: CloudSyncManagerProtocol
    let memoryCloudSyncManager: MemoryCloudSyncManagerProtocol
    let mutationGate: CloudSynchronizationMutationGate
    let categoryOperationGate: CloudCategoryOperationGate
    let userDefaults: UserDefaults
    let localFileURL: URL?
    let localDeletionFileURL: URL?
    let localRecoveryFileURL: URL?

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        cloudSyncManager: CloudSyncManagerProtocol = CloudSyncManager(),
        memoryCloudSyncManager: MemoryCloudSyncManagerProtocol? = nil,
        documentsURL: URL? = nil,
        userDefaults: UserDefaults = .standard,
        mutationGate: CloudSynchronizationMutationGate = .shared,
        categoryOperationGate: CloudCategoryOperationGate = .shared
    ) {
        self.settingsManager = settingsManager
        self.cloudSyncManager = cloudSyncManager
        self.memoryCloudSyncManager = memoryCloudSyncManager
            ?? MemoryCloudSyncManager(settingsManager: settingsManager)
        self.mutationGate = mutationGate
        self.categoryOperationGate = categoryOperationGate
        self.userDefaults = userDefaults
        let resolvedDocumentsURL = documentsURL
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        self.localFileURL = resolvedDocumentsURL?.appendingPathComponent(Self.fileName)
        self.localDeletionFileURL = resolvedDocumentsURL?.appendingPathComponent(Self.deletionFileName)
        self.localRecoveryFileURL = resolvedDocumentsURL?.appendingPathComponent(Self.recoveryFileName)
    }

    // MARK: - Public

    func getItems() -> [MemoryItem] {
        let items = (try? loadItemsForDisplay()) ?? []
        let markers = (try? loadDeletionMarkers()) ?? []
        return applying(markers, to: items)
    }

    func synchronize() async throws {
        let requiredCloudIntent = settingsManager.getIsCloudSyncEnabled()
        let memoryCloudEnabled = settingsManager.getIsMemoryCloudSyncEnabled()
        guard requiredCloudIntent || memoryCloudEnabled else { return }
        try await performSerializedIfNeeded(requiredCloudIntent: requiredCloudIntent) { [self] in
            try migrateFromUserDefaultsIfNeeded()
            if requiredCloudIntent {
                try await reconcile(localItems: loadFromLocal(), requiredCloudIntent: requiredCloudIntent)
            }
            if memoryCloudEnabled {
                try await reconcileMemoryCloud()
            }
        }
    }

    func add(_ item: MemoryItem) async throws {
        let requiredCloudIntent = settingsManager.getIsCloudSyncEnabled()
        try await performSerializedIfNeeded(requiredCloudIntent: requiredCloudIntent) { [self] in
            try await addItem(item, requiredCloudIntent: requiredCloudIntent)
            if settingsManager.getIsMemoryCloudSyncEnabled() {
                try await memoryCloudSyncManager.pushItem(
                    item, namespace: settingsManager.getMemoryCloudNamespace()
                )
            }
        }
    }

    func update(_ item: MemoryItem) async throws {
        let requiredCloudIntent = settingsManager.getIsCloudSyncEnabled()
        try await performSerializedIfNeeded(requiredCloudIntent: requiredCloudIntent) { [self] in
            try await updateItem(item, requiredCloudIntent: requiredCloudIntent)
            if settingsManager.getIsMemoryCloudSyncEnabled() {
                try await memoryCloudSyncManager.upsertItem(
                    item, namespace: settingsManager.getMemoryCloudNamespace()
                )
            }
        }
    }

    func delete(id: UUID) async throws {
        let requiredCloudIntent = settingsManager.getIsCloudSyncEnabled()
        try await performSerializedIfNeeded(requiredCloudIntent: requiredCloudIntent) { [self] in
            try await deleteItem(id: id, requiredCloudIntent: requiredCloudIntent)
            if settingsManager.getIsMemoryCloudSyncEnabled() {
                let namespace = settingsManager.getMemoryCloudNamespace()
                try await memoryCloudSyncManager.deleteItem(id: id, namespace: namespace)
                try await memoryCloudSyncManager.writeTombstone(id: id, deletedAt: Date(), namespace: namespace)
            }
        }
    }

    func deleteSynchronized(id: UUID) async throws {
        guard settingsManager.getIsCloudSyncEnabled() else {
            throw CloudDataManagementError.cloudSyncDisabled
        }
        try await performSerializedIfNeeded(requiredCloudIntent: true) { [self] in
            try await deleteItem(id: id, requiredCloudIntent: true)
            if settingsManager.getIsMemoryCloudSyncEnabled() {
                let namespace = settingsManager.getMemoryCloudNamespace()
                try await memoryCloudSyncManager.deleteItem(id: id, namespace: namespace)
                try await memoryCloudSyncManager.writeTombstone(id: id, deletedAt: Date(), namespace: namespace)
            }
        }
    }

    func deleteAll() async throws {
        let requiredCloudIntent = settingsManager.getIsCloudSyncEnabled()
        try await performSerializedIfNeeded(requiredCloudIntent: requiredCloudIntent) { [self] in
            let localItems = (try? loadFromLocal()) ?? []
            try await deleteAllItems(requiredCloudIntent: requiredCloudIntent)
            if settingsManager.getIsMemoryCloudSyncEnabled() {
                let namespace = settingsManager.getMemoryCloudNamespace()
                for item in localItems {
                    try await memoryCloudSyncManager.writeTombstone(
                        id: item.id, deletedAt: Date(), namespace: namespace
                    )
                }
            }
        }
    }

    func deleteLocalData() throws {
        try migrateFromUserDefaultsIfNeeded()
        try saveToLocal([])
        try saveDeletionMarkers([])
        if let localRecoveryFileURL, FileManager.default.fileExists(atPath: localRecoveryFileURL.path) {
            try FileManager.default.removeItem(at: localRecoveryFileURL)
        }
    }

    func purgeLocalData(through marker: CloudPurgeMarker) throws {
        try migrateFromUserDefaultsIfNeeded()
        try saveToLocal(try loadFromLocal().filter { $0.updatedAt > marker.deletedAt })
        try saveDeletionMarkers(try loadDeletionMarkers().filter { $0.deletedAt > marker.deletedAt })
        if let localRecoveryFileURL,
           let recoveryItems = try decodeIfPresent([MemoryItem].self, at: localRecoveryFileURL) {
            let retained = recoveryItems.filter { $0.updatedAt > marker.deletedAt }
            if retained.isEmpty {
                try FileManager.default.removeItem(at: localRecoveryFileURL)
            } else {
                try writeAndValidate(retained.sorted(by: recoverySort), to: localRecoveryFileURL)
            }
        }
    }

    func validateLocalReset() throws {
        _ = try loadFromLocal()
        _ = try loadDeletionMarkers()
        _ = try decodeIfPresent([MemoryItem].self, at: localRecoveryFileURL)
    }
}

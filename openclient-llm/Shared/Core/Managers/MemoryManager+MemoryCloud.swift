//
//  MemoryManager+MemoryCloud.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - LiteLLM Memory Cloud

extension MemoryManager {
    /// Pulls the LiteLLM namespace, merges it into the local store by item id and `updatedAt`,
    /// then publishes only what the namespace is missing. Skipping converged rows matters beyond
    /// traffic: LiteLLM answers `403` when a team member rewrites a teammate's row.
    ///
    /// Local deletion markers are published too. A delete made offline or with sync off has no
    /// tombstone yet, and removing just the live entry lets another device push its copy back.
    func reconcileMemoryCloud() async throws {
        let namespace = settingsManager.getMemoryCloudNamespace()
        let prefix = memoryCloudSyncManager.keyPrefix(namespace: namespace)
        let entries = try await memoryCloudSyncManager.fetchAllEntries(namespace: namespace)
        let remoteItems = entries.compactMap { memoryCloudSyncManager.memoryItem(for: $0, keyPrefix: prefix) }
        let remoteMarkers = memoryCloudSyncManager.tombstones(from: entries, namespace: namespace).map {
            CloudDeletionMarker(id: $0.id, deletedAt: $0.deletedAt)
        }
        let markers = mergeDeletionMarkers(try loadDeletionMarkers(), remoteMarkers)
        try saveDeletionMarkers(markers)
        let merge = try mergeItems(local: try loadFromLocal(), cloud: remoteItems, deletionMarkers: markers)
        try preserveForRecovery(merge.losingItems)
        try saveToLocal(merge.items)

        let publishedDeletions = Dictionary(
            remoteMarkers.map { ($0.id, $0.deletedAt) }, uniquingKeysWith: { max($0, $1) }
        )
        for marker in markers {
            let publishedAt = publishedDeletions[marker.id] ?? .distantPast
            guard marker.deletedAt.timeIntervalSince(publishedAt) >= Self.wireDatePrecision else { continue }
            try await memoryCloudSyncManager.writeTombstone(
                id: marker.id, deletedAt: marker.deletedAt, namespace: namespace
            )
        }
        for item in merge.items where !remoteItems.contains(where: { isMirrored(item, as: $0) }) {
            try await memoryCloudSyncManager.upsertItem(item, namespace: namespace)
        }
        let mergedIds = Set(merge.items.map(\.id))
        for id in Set(remoteItems.map(\.id)).subtracting(mergedIds) {
            try await memoryCloudSyncManager.deleteItem(id: id, namespace: namespace)
        }
    }

    /// Pushes the stored revision of an item, which carries the `updatedAt` other devices compare.
    func pushToMemoryCloud(id: UUID, isNew: Bool) async {
        await performMemoryCloudPush { [self] namespace in
            guard let item = try loadFromLocal().first(where: { $0.id == id }) else { return }
            if isNew {
                try await memoryCloudSyncManager.pushItem(item, namespace: namespace)
            } else {
                try await memoryCloudSyncManager.upsertItem(item, namespace: namespace)
            }
        }
    }

    /// Publishes the stored deletion markers, so tombstones carry the same revision the local
    /// merge uses. The tombstone goes first: if the live delete then fails, devices still converge.
    func pushDeletionsToMemoryCloud(_ isIncluded: (CloudDeletionMarker) -> Bool) async {
        let markers = ((try? loadDeletionMarkers()) ?? []).filter(isIncluded)
        await performMemoryCloudPush { [self] namespace in
            for marker in markers {
                try await memoryCloudSyncManager.writeTombstone(
                    id: marker.id, deletedAt: marker.deletedAt, namespace: namespace
                )
                try await memoryCloudSyncManager.deleteItem(id: marker.id, namespace: namespace)
            }
        }
    }
}

// MARK: - Private

private extension MemoryManager {
    /// ISO 8601 timestamps on the wire carry milliseconds.
    static var wireDatePrecision: TimeInterval { 0.001 }

    /// The local store is already updated when a push runs, so a failed push is logged, not thrown.
    /// Throwing would report a lost change and make the save-memory tool retry into a duplicate;
    /// the next `reconcileMemoryCloud()` publishes whatever did not arrive and surfaces the error.
    func performMemoryCloudPush(_ push: (String) async throws -> Void) async {
        guard settingsManager.getIsMemoryCloudSyncEnabled() else { return }
        do {
            try await push(settingsManager.getMemoryCloudNamespace())
        } catch {
            LogManager.error("Memory Cloud push failed: \(error.localizedDescription)")
        }
    }

    func isMirrored(_ item: MemoryItem, as remote: MemoryItem) -> Bool {
        item.id == remote.id
            && item.content == remote.content
            && item.isEnabled == remote.isEnabled
            && item.source == remote.source
            && abs(item.updatedAt.timeIntervalSince(remote.updatedAt)) < Self.wireDatePrecision
    }
}

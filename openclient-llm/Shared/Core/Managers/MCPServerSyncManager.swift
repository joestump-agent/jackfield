//
//  MCPServerSyncManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol MCPServerSyncManagerProtocol: Sendable {
    func synchronize() async throws
    func deleteSynchronized(serverId: UUID) async throws
}

// Safety: SettingsManager and KeychainManager are thread-safe facades over UserDefaults and
// SecItem. Cloud operations are async and serialized through the shared gates.
final class MCPServerSyncManager: MCPServerSyncManagerProtocol, @unchecked Sendable {
    // MARK: - Properties

    private let settingsManager: SettingsManagerProtocol
    private let keychainManager: KeychainManagerProtocol
    private let cloudSyncManager: CloudSyncManagerProtocol
    private let mutationGate: CloudSynchronizationMutationGate
    private let categoryOperationGate: CloudCategoryOperationGate

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        keychainManager: KeychainManagerProtocol = KeychainManager(),
        cloudSyncManager: CloudSyncManagerProtocol = CloudSyncManager(),
        mutationGate: CloudSynchronizationMutationGate = .shared,
        categoryOperationGate: CloudCategoryOperationGate = .shared
    ) {
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.cloudSyncManager = cloudSyncManager
        self.mutationGate = mutationGate
        self.categoryOperationGate = categoryOperationGate
    }

    // MARK: - Public

    func synchronize() async throws {
        let requiredCloudIntent = settingsManager.getIsCloudSyncEnabled()
        guard requiredCloudIntent else { return }
        try await performSerialized(requiredCloudIntent: requiredCloudIntent) { [self] in
            try await reconcile()
        }
    }

    func deleteSynchronized(serverId: UUID) async throws {
        guard settingsManager.getIsCloudSyncEnabled() else {
            throw CloudDataManagementError.cloudSyncDisabled
        }
        try await performSerialized(requiredCloudIntent: true) { [self] in
            try await deleteItem(serverId: serverId)
        }
    }

    // MARK: - Private

    private func performSerialized(
        requiredCloudIntent: Bool,
        _ operation: @escaping @MainActor @Sendable () async throws -> Void
    ) async throws {
        if requiredCloudIntent {
            try await mutationGate.perform {
                try await self.checkCloudIntent(requiredCloudIntent)
                try await self.categoryOperationGate.perform {
                    try await self.checkCloudIntent(requiredCloudIntent)
                    try await operation()
                }
            }
        } else {
            try await categoryOperationGate.perform(operation)
        }
    }

    private func reconcile() async throws {
        let snapshot = try await cloudSyncManager.loadMCPServerSyncSnapshot()
        try checkCloudIntent(true)
        var markers = snapshot.deletionMarkers
        if let purgeMarker = snapshot.purgeMarker {
            let staleServers = (snapshot.servers ?? []).filter { $0.updatedAt <= purgeMarker.deletedAt }
            markers = mergeDeletionMarkers(
                markers,
                staleServers.map { CloudDeletionMarker(id: $0.id, deletedAt: purgeMarker.deletedAt) }
            )
        }
        var winners: [UUID: MCPServerConfiguration] = [:]
        for server in snapshot.servers ?? [] { winners[server.id] = server }
        let localServers = settingsManager.getPersonalMCPServers()
        for server in localServers {
            if let current = winners[server.id], current.updatedAt >= server.updatedAt { continue }
            winners[server.id] = server
        }
        let markerByID = Dictionary(uniqueKeysWithValues: markers.map { ($0.id, $0) })
        let merged = winners.values.filter { server in
            guard server.updatedAt > (snapshot.purgeMarker?.deletedAt ?? .distantPast) else { return false }
            guard let marker = markerByID[server.id] else { return true }
            return server.updatedAt > marker.deletedAt
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        guard Set(merged.map(\.id)).count == merged.count else {
            throw CloudSyncError.cloudContentChanged
        }
        settingsManager.setPersonalMCPServers(merged)
        deleteSecrets(serverIds: Set(localServers.map(\.id)).subtracting(merged.map(\.id)))
        try await cloudSyncManager.applyMCPServerSyncOutput(
            servers: merged,
            deletionMarkers: markers,
            basedOn: snapshot
        )
    }

    private func deleteItem(serverId: UUID) async throws {
        let localServers = settingsManager.getPersonalMCPServers()
        var relevantServers = localServers.filter { $0.id == serverId }
        let snapshot = try await cloudSyncManager.loadMCPServerSyncSnapshot()
        try checkCloudIntent(true)
        var markers = mergeDeletionMarkers([], snapshot.deletionMarkers)
        relevantServers += (snapshot.servers ?? []).filter { $0.id == serverId }
        if relevantServers.isEmpty, let existing = markers.first(where: { $0.id == serverId }) {
            try await cloudSyncManager.deleteMCPServerFromCloud(serverId, deletedAt: existing.deletedAt)
            return
        }
        let newestRevision = relevantServers.map(\.updatedAt).max() ?? Date()
        let deletionFloor = max(
            newestRevision, markers.first { $0.id == serverId }?.deletedAt ?? .distantPast
        )
        let proposedMarker = CloudDeletionMarker(id: serverId, deletedAt: nextRevision(after: deletionFloor))
        let markerData = try SyncJSONCoding.makeEncoder().encode(proposedMarker)
        let marker = try SyncJSONCoding.makeDecoder().decode(CloudDeletionMarker.self, from: markerData)
        markers = mergeDeletionMarkers(markers, [marker])
        settingsManager.setPersonalMCPServers(localServers.filter { $0.id != serverId })
        deleteSecrets(serverIds: [serverId])
        try await cloudSyncManager.deleteMCPServerFromCloud(serverId, deletedAt: marker.deletedAt)
    }

    /// Credentials never sync, so each device removes its own copy when a deletion reaches it.
    private func deleteSecrets(serverIds: Set<UUID>) {
        for serverId in serverIds.map(\.uuidString) {
            keychainManager.deleteMCPServerSecrets(serverId: serverId)
            settingsManager.setPersonalMCPServerOAuthMetadata(nil, serverId: serverId)
        }
    }

    private func mergeDeletionMarkers(
        _ local: [CloudDeletionMarker],
        _ cloud: [CloudDeletionMarker]
    ) -> [CloudDeletionMarker] {
        var merged: [UUID: CloudDeletionMarker] = [:]
        for marker in local + cloud {
            if let current = merged[marker.id], current.deletedAt >= marker.deletedAt { continue }
            merged[marker.id] = marker
        }
        return merged.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private func nextRevision(after revision: Date) -> Date {
        let floor = max(Date(), revision).timeIntervalSince1970.rounded(.down)
        return Date(timeIntervalSince1970: floor + 1)
    }

    private func checkCloudIntent(_ requiredCloudIntent: Bool) throws {
        try Task.checkCancellation()
        guard !requiredCloudIntent || settingsManager.getIsCloudSyncEnabled() else {
            throw CancellationError()
        }
    }
}

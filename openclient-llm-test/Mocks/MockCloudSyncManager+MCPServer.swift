//
//  MockCloudSyncManager+MCPServer.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

extension MockCloudSyncManager {
    func loadMCPServerSyncSnapshot() async throws -> MCPServerCloudSyncSnapshot {
        if let mcpServerLoadError { throw mcpServerLoadError }
        try requireCloudAvailable()
        return MCPServerCloudSyncSnapshot(
            session: mockSession,
            servers: cloudMCPServers,
            deletionMarkers: cloudMCPServerDeletionMarkers,
            configurationsData: nil,
            deletionMarkerData: nil,
            purgeMarker: purgeMarker
        )
    }

    func applyMCPServerSyncOutput(
        servers: [MCPServerConfiguration],
        deletionMarkers: [CloudDeletionMarker],
        basedOn snapshot: MCPServerCloudSyncSnapshot
    ) async throws {
        mcpServerApplyCallCount += 1
        if let syncError { throw syncError }
        try requireCloudAvailable()
        cloudMCPServers = servers
        cloudMCPServerDeletionMarkers = deletionMarkers
    }

    func deleteMCPServerFromCloud(_ serverId: UUID, deletedAt: Date) async throws {
        if let syncError { throw syncError }
        try requireCloudAvailable()
        deletedMCPServerIds.append(serverId)
        cloudMCPServers?.removeAll { $0.id == serverId }
        if let index = cloudMCPServerDeletionMarkers.firstIndex(where: { $0.id == serverId }) {
            if cloudMCPServerDeletionMarkers[index].deletedAt < deletedAt {
                cloudMCPServerDeletionMarkers[index] = CloudDeletionMarker(
                    id: serverId, deletedAt: deletedAt
                )
            }
        } else {
            cloudMCPServerDeletionMarkers.append(
                CloudDeletionMarker(id: serverId, deletedAt: deletedAt)
            )
        }
    }
}

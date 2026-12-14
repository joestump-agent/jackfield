//
//  CloudSyncManager+PersonalMCPServers.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - MCPServerCloudSyncSnapshot

nonisolated struct MCPServerCloudSyncSnapshot: Sendable {
    let session: CloudSyncSession
    let servers: [MCPServerConfiguration]?
    let deletionMarkers: [CloudDeletionMarker]
    let configurationsData: Data?
    let deletionMarkerData: Data?
    var purgeMarker: CloudPurgeMarker?

    init(
        session: CloudSyncSession,
        servers: [MCPServerConfiguration]?,
        deletionMarkers: [CloudDeletionMarker],
        configurationsData: Data?,
        deletionMarkerData: Data?,
        purgeMarker: CloudPurgeMarker? = nil
    ) {
        self.session = session
        self.servers = servers
        self.deletionMarkers = deletionMarkers
        self.configurationsData = configurationsData
        self.deletionMarkerData = deletionMarkerData
        self.purgeMarker = purgeMarker
    }
}

// MARK: - CloudSyncManager

extension CloudSyncManager {
    func writeMCPServerValue<Value: Codable>(_ value: Value, to url: URL) throws {
        let encoder = SyncJSONCoding.makeEncoder()
        let data = try encoder.encode(value)
        if fileManager.fileExists(atPath: url.path), try Data(contentsOf: url) == data { return }
        try ensureDirectoryExists(at: url.deletingLastPathComponent())
        try data.write(to: url, options: .atomic)
        let writtenData = try Data(contentsOf: url)
        guard writtenData == data else { throw CloudSyncError.cloudContentChanged }
        let decoded = try SyncJSONCoding.makeDecoder().decode(Value.self, from: writtenData)
        guard try encoder.encode(decoded) == data else { throw CloudSyncError.cloudContentChanged }
    }

    func loadMCPServerSnapshot() async throws -> MCPServerCloudSyncSnapshot {
        let session = try makeCategorySession()
        return try await fileCoordinator.read(at: session.containerURL) { containerURL in
            try validateCategorySession(session)
            let snapshot = try makeMCPServerSnapshot(session: session, containerURL: containerURL)
            try validateCategorySession(session)
            return snapshot
        }
    }

    func applyMCPServerOutput(
        servers: [MCPServerConfiguration],
        deletionMarkers: [CloudDeletionMarker],
        basedOn snapshot: MCPServerCloudSyncSnapshot
    ) async throws {
        try validateCategorySession(snapshot.session)
        try await fileCoordinator.write(at: snapshot.session.containerURL, options: []) { containerURL in
            try validateCategorySession(snapshot.session)
            let current = try makeMCPServerSnapshot(session: snapshot.session, containerURL: containerURL)
            guard current.configurationsData == snapshot.configurationsData,
                  current.deletionMarkerData == snapshot.deletionMarkerData,
                  current.purgeMarker == snapshot.purgeMarker else {
                throw CloudSyncError.cloudContentChanged
            }
            try writeMCPServerOutput(
                servers: servers,
                deletionMarkers: deletionMarkers,
                session: snapshot.session,
                containerURL: containerURL
            )
            try validateCategorySession(snapshot.session)
        }
    }
}

// MARK: - Private

extension CloudSyncManager {
    func makeMCPServerSnapshot(
        session: CloudSyncSession,
        containerURL: URL
    ) throws -> MCPServerCloudSyncSnapshot {
        let documentsURL = containerURL.appendingPathComponent("Documents", isDirectory: true)
        try validateCategoryManifest(in: documentsURL)
        let configurationsURL = documentsURL.appendingPathComponent("MCPServerConfigurations.json")
        let markerURL = documentsURL.appendingPathComponent("MCPServerTombstones.json")
        try requireCategoryFileReady(at: configurationsURL)
        try requireCategoryFileReady(at: markerURL)
        let configurationsData: Data?
        if fileManager.fileExists(atPath: configurationsURL.path) {
            configurationsData = try Data(contentsOf: configurationsURL)
        } else {
            configurationsData = nil
        }
        let markerData: Data?
        if fileManager.fileExists(atPath: markerURL.path) {
            markerData = try Data(contentsOf: markerURL)
        } else {
            markerData = nil
        }
        let purgeMarker = try readPurgeMarker(in: documentsURL)
        let servers = try configurationsData.map {
            try SyncJSONCoding.makeDecoder().decode([MCPServerConfiguration].self, from: $0)
        }
        let rawMarkers = try markerData.map {
            try SyncJSONCoding.makeDecoder().decode([CloudDeletionMarker].self, from: $0)
        } ?? []
        let markers = newestMCPServerMarkers(rawMarkers)
        let markerByID = Dictionary(uniqueKeysWithValues: markers.map { ($0.id, $0) })
        let eligibleServers = servers?.filter { server in
            guard server.updatedAt > (purgeMarker?.deletedAt ?? .distantPast) else { return false }
            guard let marker = markerByID[server.id] else { return true }
            return server.updatedAt > marker.deletedAt
        }
        return MCPServerCloudSyncSnapshot(
            session: session,
            servers: eligibleServers,
            deletionMarkers: markers,
            configurationsData: configurationsData,
            deletionMarkerData: markerData,
            purgeMarker: purgeMarker
        )
    }

    func writeMCPServerOutput(
        servers: [MCPServerConfiguration],
        deletionMarkers: [CloudDeletionMarker],
        session: CloudSyncSession,
        containerURL: URL
    ) throws {
        let markers = newestMCPServerMarkers(deletionMarkers)
        guard markers.count == Set(deletionMarkers.map(\.id)).count else {
            throw CloudSyncError.cloudContentChanged
        }
        let markerByID = Dictionary(uniqueKeysWithValues: markers.map { ($0.id, $0) })
        let purgeMarker = try readPurgeMarker(
            in: containerURL.appendingPathComponent("Documents", isDirectory: true)
        )
        let eligibleServers = servers.filter { server in
            guard server.updatedAt > (purgeMarker?.deletedAt ?? .distantPast) else { return false }
            guard let marker = markerByID[server.id] else { return true }
            return server.updatedAt > marker.deletedAt
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        guard Set(eligibleServers.map(\.id)).count == eligibleServers.count else {
            throw CloudSyncError.cloudContentChanged
        }

        let documentsURL = containerURL.appendingPathComponent("Documents", isDirectory: true)
        try ensureDirectoryExists(at: documentsURL)
        try writeCategoryManifestIfNeeded(in: documentsURL)
        try validateCategorySession(session)
        try writeMCPServerValue(markers, to: documentsURL.appendingPathComponent("MCPServerTombstones.json"))
        try validateCategorySession(session)
        try writeMCPServerValue(
            eligibleServers,
            to: documentsURL.appendingPathComponent("MCPServerConfigurations.json")
        )
        try validateCategorySession(session)
    }

    func newestMCPServerMarkers(_ markers: [CloudDeletionMarker]) -> [CloudDeletionMarker] {
        var newestByID: [UUID: CloudDeletionMarker] = [:]
        for marker in markers where (newestByID[marker.id]?.deletedAt ?? .distantPast) < marker.deletedAt {
            newestByID[marker.id] = marker
        }
        return newestByID.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    func loadMCPServerDeletionMarkers(in documentsURL: URL) throws -> [CloudDeletionMarker] {
        let markers = try decodeIfPresent(
            [CloudDeletionMarker].self,
            at: documentsURL.appendingPathComponent("MCPServerTombstones.json")
        ) ?? []
        var newestById: [UUID: CloudDeletionMarker] = [:]
        for marker in markers {
            if let current = newestById[marker.id], current.deletedAt >= marker.deletedAt { continue }
            newestById[marker.id] = marker
        }
        return newestById.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }
}

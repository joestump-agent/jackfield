//
//  MemoryManager+MemoryCloud.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Modifications copyright © 2026 Joe Stump.
//

import Foundation

// MARK: - LiteLLM Memory Cloud

extension MemoryManager {
    /// The namespace to sync with, or `nil` while sync is off. Sync never runs without a namespace.
    var memoryCloudNamespace: String? {
        guard settingsManager.getIsMemoryCloudSyncEnabled() else { return nil }
        let namespace = MemoryCloudSyncManager.normalizedNamespace(settingsManager.getMemoryCloudNamespace())
        return namespace.isEmpty ? nil : namespace
    }

    var lockedMemoryCloudIds: Set<UUID> {
        Set(getMemoryCloudStatuses().filter(\.value.isLocked).keys)
    }

    func getMemoryCloudStatuses() -> [UUID: MemoryCloudItemStatus] {
        guard memoryCloudNamespace != nil, let state = try? loadMemoryCloudState() else { return [:] }
        return Dictionary(uniqueKeysWithValues: state.statuses.compactMap { key, status in
            UUID(uuidString: key).map { ($0, status) }
        })
    }

    func checkMemoryCloudLock(id: UUID) throws {
        if lockedMemoryCloudIds.contains(id) { throw MemoryCloudItemError.locked }
    }

    func synchronizeMemoryCloud() async throws {
        guard memoryCloudNamespace != nil else { return }
        let (previousItems, previousStatuses) = (getItems(), getMemoryCloudStatuses())
        defer {
            if getItems() != previousItems || getMemoryCloudStatuses() != previousStatuses {
                NotificationCenter.default.post(name: Self.memoryDidChangeExternallyNotification, object: nil)
            }
        }
        try await performSerializedIfNeeded(requiredCloudIntent: settingsManager.getIsCloudSyncEnabled()) { [self] in
            try migrateFromUserDefaultsIfNeeded()
            try await reconcileMemoryCloud()
        }
    }

    /// Pulls the LiteLLM namespace, merges it into the local store by item id and `updatedAt`,
    /// then publishes only what the namespace is missing. Skipping converged rows matters beyond
    /// traffic: LiteLLM answers `403` when a team member rewrites a teammate's row.
    ///
    /// Local deletion markers are published too. A delete made offline or with sync off has no
    /// tombstone yet, and removing just the live entry lets another device push its copy back.
    func reconcileMemoryCloud() async throws {
        guard let session = currentMemoryCloudSession() else { return }
        var state = try await resolveMemoryCloudUser(in: session)
        let entries = try await memoryCloudSyncManager.fetchAllEntries(namespace: session.namespace)
        try checkMemoryCloudSession(session)
        let remote = makeRemote(entries: entries, state: state, namespace: session.namespace)

        let localItems = try loadFromLocal()
        let departedIds = state.ids { $0 == .teammate }.subtracting(remote.items.map(\.id))
        let ownItems = localItems.filter { !remote.lockedIds.contains($0.id) && !departedIds.contains($0.id) }
        try preserveForRecovery(localItems.filter { item in
            guard !ownItems.contains(item) else { return false }
            return !remote.items.contains { $0.id == item.id && isMirrored(item, as: $0) }
        })
        // The marker keeps an iCloud copy of a departed memory from coming back as the user's own.
        let departedMarkers = localItems.filter { departedIds.contains($0.id) }.map {
            CloudDeletionMarker(id: $0.id, deletedAt: max(Date(), $0.updatedAt))
        }
        let markers = mergeDeletionMarkers(
            try loadDeletionMarkers().filter { !remote.lockedIds.contains($0.id) }, remote.markers + departedMarkers
        )
        try saveDeletionMarkers(markers)
        let merge = try mergeItems(local: ownItems, cloud: remote.items, deletionMarkers: markers)
        try preserveForRecovery(merge.losingItems)
        try saveToLocal(merge.items)

        state.statuses = [:]
        for item in merge.items where remote.lockedIds.contains(item.id) { state[item.id] = .teammate }
        try saveMemoryCloudState(state)
        try await publish(merge.items, markers: markers, remote: remote, session: session, state: &state)
    }

    /// Pushes the stored revision of an item, which carries the `updatedAt` other devices compare.
    func pushToMemoryCloud(id: UUID, isNew: Bool) async {
        guard let session = currentMemoryCloudSession() else { return }
        var status: MemoryCloudItemStatus?
        var userId: String?
        do {
            guard let item = try loadFromLocal().first(where: { $0.id == id }) else { return }
            if isNew {
                userId = try await memoryCloudSyncManager.pushItem(item, namespace: session.namespace).userId
            } else {
                try await memoryCloudSyncManager.upsertItem(item, namespace: session.namespace)
            }
        } catch {
            status = await memoryCloudStatus(for: error)
            LogManager.error("Memory Cloud push failed: \(error.localizedDescription)")
        }
        updateMemoryCloudState(in: session) { state in
            state[id] = status
            state.userId = state.userId ?? userId
        }
    }

    /// Publishes the stored deletion markers, so tombstones carry the same revision the local
    /// merge uses. The tombstone goes first: if the live delete then fails, devices still converge.
    func pushDeletionsToMemoryCloud(_ isIncluded: (CloudDeletionMarker) -> Bool) async {
        guard let session = currentMemoryCloudSession() else { return }
        let lockedIds = lockedMemoryCloudIds
        let markers = ((try? loadDeletionMarkers()) ?? []).filter { isIncluded($0) && !lockedIds.contains($0.id) }
        for marker in markers {
            do {
                try await memoryCloudSyncManager.writeTombstone(
                    id: marker.id, deletedAt: marker.deletedAt, namespace: session.namespace
                )
                try await memoryCloudSyncManager.deleteItem(id: marker.id, namespace: session.namespace)
                updateMemoryCloudState(in: session) { $0[marker.id] = nil }
            } catch let error as MemoryCloudItemError {
                let status = await memoryCloudStatus(for: error)
                updateMemoryCloudState(in: session) { $0[marker.id] = status == .pending ? nil : status }
            } catch {
                LogManager.error("Memory Cloud delete failed: \(error.localizedDescription)")
                return
            }
        }
    }

    func saveMemoryCloudState(_ state: MemoryCloudState) throws {
        try writeAndValidate(state, to: memoryCloudStateFileURL)
    }
}

// MARK: - Private

/// The settings a sync started with. Requests read the current server, so a sync must stop when the
/// server, the key or the namespace changes, or it would send memories somewhere the user left.
private struct MemoryCloudSession: Equatable {
    let namespace: String
    let scope: String
}

private struct MemoryCloudRemote {
    let items: [MemoryItem]
    let markers: [CloudDeletionMarker]
    /// Memories that belong to another LiteLLM user.
    let lockedIds: Set<UUID>
}

private extension MemoryManager {
    /// ISO 8601 timestamps on the wire carry milliseconds.
    static var wireDatePrecision: TimeInterval { 0.001 }

    func currentMemoryCloudSession() -> MemoryCloudSession? {
        memoryCloudNamespace.map {
            MemoryCloudSession(namespace: $0, scope: settingsManager.getMCPAuthorizationScope())
        }
    }

    func checkMemoryCloudSession(_ session: MemoryCloudSession) throws {
        try Task.checkCancellation()
        guard currentMemoryCloudSession() == session else { throw CancellationError() }
    }

    /// A `403` also means that the key lost access to the memory API. That must not lock the user's own
    /// memory, so a refusal only counts while the API still answers.
    func memoryCloudStatus(for error: Error) async -> MemoryCloudItemStatus {
        guard let error = error as? MemoryCloudItemError else { return .pending }
        guard error == .refused else { return error.status }
        return (try? await memoryCloudSyncManager.probeAvailability()) == true ? .refused : .pending
    }

    func loadMemoryCloudState() throws -> MemoryCloudState {
        try decodeIfPresent(MemoryCloudState.self, at: memoryCloudStateFileURL) ?? MemoryCloudState()
    }

    /// A new key can belong to another user. Teammate marks stay, so copies of their memories are
    /// never published as the new user's own.
    func loadMemoryCloudState(in session: MemoryCloudSession) throws -> MemoryCloudState {
        var state = try loadMemoryCloudState()
        guard state.scope != session.scope else { return state }
        state.scope = session.scope
        state.userId = nil
        state.didLookUpUser = false
        return state
    }

    func updateMemoryCloudState(in session: MemoryCloudSession, _ mutate: (inout MemoryCloudState) -> Void) {
        do {
            var state = try loadMemoryCloudState(in: session)
            mutate(&state)
            try saveMemoryCloudState(state)
        } catch {
            LogManager.error("Memory Cloud state could not be saved: \(error.localizedDescription)")
        }
    }

    func resolveMemoryCloudUser(in session: MemoryCloudSession) async throws -> MemoryCloudState {
        var state = try loadMemoryCloudState(in: session)
        guard state.userId == nil, !state.didLookUpUser else { return state }
        state.userId = try await memoryCloudSyncManager.currentUser()?.userId
        state.didLookUpUser = true
        return state
    }

    func makeRemote(entries: [LiteLLMMemoryEntry], state: MemoryCloudState, namespace: String) -> MemoryCloudRemote {
        let prefix = memoryCloudSyncManager.keyPrefix(namespace: namespace)
        let previouslyLocked = state.ids(where: \.isLocked)
        var items: [MemoryItem] = []
        var owners: [UUID: String] = [:]
        var lockedIds: Set<UUID> = []
        for entry in entries {
            guard let item = memoryCloudSyncManager.memoryItem(for: entry, keyPrefix: prefix) else { continue }
            items.append(item)
            owners[item.id] = entry.userId
            // Without both users, a refused change is the only sign that someone else owns the memory.
            let isForeign = if let userId = state.userId, let owner = entry.userId {
                owner != userId
            } else {
                previouslyLocked.contains(item.id)
            }
            if isForeign { lockedIds.insert(item.id) }
        }
        // LiteLLM lets any member store a tombstone, so one only counts when the memory's owner wrote it.
        let tombstones = memoryCloudSyncManager.tombstones(from: entries, namespace: namespace).filter {
            guard let owner = owners[$0.id], let author = $0.userId else { return true }
            return owner == author
        }
        return MemoryCloudRemote(
            items: items,
            markers: tombstones.map { CloudDeletionMarker(id: $0.id, deletedAt: $0.deletedAt) },
            lockedIds: lockedIds
        )
    }

    /// Sends what the namespace is missing. A failure that concerns one memory is recorded on it and the
    /// rest continue. Any other failure stops the sync and leaves the unsent memories marked as pending.
    func publish(
        _ items: [MemoryItem],
        markers: [CloudDeletionMarker],
        remote: MemoryCloudRemote,
        session: MemoryCloudSession,
        state: inout MemoryCloudState
    ) async throws {
        var unsent = items.filter { item in
            !remote.lockedIds.contains(item.id) && !remote.items.contains { isMirrored(item, as: $0) }
        }
        let remoteIds = Set(remote.items.map(\.id))
        do {
            try await publishTombstones(markers, remote: remote, session: session)
            while let item = unsent.first {
                try checkMemoryCloudSession(session)
                do {
                    let entry = try await memoryCloudSyncManager.upsertItem(item, namespace: session.namespace)
                    if state.userId == nil, !remoteIds.contains(item.id) { state.userId = entry.userId }
                } catch let error as MemoryCloudItemError {
                    state[item.id] = error.status
                }
                unsent.removeFirst()
            }
            for id in remoteIds.subtracting(items.map(\.id)) {
                try checkMemoryCloudSession(session)
                do {
                    try await memoryCloudSyncManager.deleteItem(id: id, namespace: session.namespace)
                } catch let error as MemoryCloudItemError {
                    state[id] = error.status
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            unsent.forEach { state[$0.id] = .pending }
            try? saveMemoryCloudState(state)
            throw error
        }
        try saveMemoryCloudState(state)
    }

    func publishTombstones(
        _ markers: [CloudDeletionMarker], remote: MemoryCloudRemote, session: MemoryCloudSession
    ) async throws {
        let published = Dictionary(remote.markers.map { ($0.id, $0.deletedAt) }, uniquingKeysWith: { max($0, $1) })
        for marker in markers {
            let publishedAt = published[marker.id] ?? .distantPast
            guard marker.deletedAt.timeIntervalSince(publishedAt) >= Self.wireDatePrecision else { continue }
            try checkMemoryCloudSession(session)
            do {
                try await memoryCloudSyncManager.writeTombstone(
                    id: marker.id, deletedAt: marker.deletedAt, namespace: session.namespace
                )
            } catch let error as MemoryCloudItemError {
                LogManager.warning("Memory Cloud tombstone refused: \(error.localizedDescription)")
            }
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

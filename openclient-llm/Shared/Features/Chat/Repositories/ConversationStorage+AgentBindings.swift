//
//  ConversationStorage+AgentBindings.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Agent Bindings

extension ConversationStorage {
    func loadAgentBindings() throws -> [ConversationAgentBinding] {
        try ensureDirectoryExists()
        return try readAgentBindings()
    }

    func readAgentBindings() throws -> [ConversationAgentBinding] {
        let url = documentsURL.appendingPathComponent(ConversationAgentBinding.fileName)
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let bindings = try makeDecoder().decode([ConversationAgentBinding].self, from: Data(contentsOf: url))
        guard Set(bindings.map(\.conversationId)).count == bindings.count else {
            throw CloudSyncError.invalidConversationData
        }
        return sortAgentBindings(bindings)
    }

    func writeAgentBindings(_ bindings: [ConversationAgentBinding]) throws {
        let url = documentsURL.appendingPathComponent(ConversationAgentBinding.fileName)
        let sorted = sortAgentBindings(bindings)
        guard !sorted.isEmpty else {
            try removeLocalFileIfPresent(url)
            return
        }
        let data = try makeEncoder().encode(sorted)
        try writeIfChanged(data, to: url)
        guard try Data(contentsOf: url) == data else { throw CloudSyncError.invalidConversationData }
    }

    func sortAgentBindings(_ bindings: [ConversationAgentBinding]) -> [ConversationAgentBinding] {
        bindings.sorted { $0.conversationId.uuidString < $1.conversationId.uuidString }
    }

    func saveAgentBinding(_ binding: ConversationAgentBinding, synchronize: Bool) throws {
        try Task.checkCancellation()
        try ensureDirectoryExists()
        if synchronize, cloudSyncManager.isCloudAvailable() {
            for attempt in 0..<2 {
                do {
                    let snapshot = try cloudSyncManager.loadConversationSyncSnapshot()
                    var plan = try makeSynchronizationPlan(snapshot: snapshot, conversationId: nil, mutation: nil)
                    try upsertAgentBinding(binding, into: &plan.output.agentBindings)
                    try commitSynchronization(plan: plan, snapshot: snapshot)
                    return
                } catch CloudSyncError.cloudContentChanged where attempt == 0 {
                    continue
                } catch CloudSyncError.requiredDownloadPending {
                    break
                } catch CloudSyncError.containerUnavailable {
                    break
                }
            }
        }
        var bindings = try readAgentBindings()
        try upsertAgentBinding(binding, into: &bindings)
        try writeAgentBindings(bindings)
    }

    func reconcileAgentBindings(
        cloud: ConversationCloudSyncSnapshot,
        conversations: [UUID],
        conversationTombstones: [ConversationTombstone],
        barrier: Date?
    ) throws -> [ConversationAgentBinding] {
        var local = try readAgentBindings()
        if let barrier {
            local.removeAll { $0.updatedAt <= barrier }
        }
        var remote = cloud.agentBindings
        if let barrier {
            remote.removeAll { $0.updatedAt <= barrier }
        }
        // A binding of a conversation the device deleted stays as the tombstone of its agent
        // context: the recents reconcile skips a context a binding names, on every device, so a
        // deleted chat does not come back while the agent still lists its context. The binding
        // is keyed by conversation id, so it names the conversation it was written for and never
        // inherits a recreated one.
        let merged = try mergeRevisionedRecords(
            local + remote,
            id: \.conversationId, date: \.updatedAt, recovery: ConversationAgentBinding.recordsDirectory
        )
        return sortAgentBindings(merged)
    }

    func importAgentBindings(_ bindings: [ConversationAgentBinding], conversationIDs: Set<UUID>) throws {
        guard !bindings.isEmpty else { return }
        var state = try readAgentBindings()
        let imported = Set(bindings.map(\.conversationId))
        guard imported.isDisjoint(with: Set(state.map(\.conversationId))),
              bindings.allSatisfy({ conversationIDs.contains($0.conversationId) }) else {
            throw CloudSyncError.invalidConversationData
        }
        state += bindings
        try writeAgentBindings(state)
    }
}

// MARK: - Private

extension ConversationStorage {
    func upsertAgentBinding(
        _ binding: ConversationAgentBinding,
        into bindings: inout [ConversationAgentBinding]
    ) throws {
        let barrier = try newestMarker(loadDeleteAllMarker(), loadLocalResetMarker())?.deletedAt
        let revision = max(Date(), barrier?.addingTimeInterval(0.001) ?? .distantPast)
        // A writer that names no sign-in, such as a chat writing its turn, keeps the one the
        // binding already has. A writer that names no card URL keeps the one it already carries.
        let existing = bindings.first { $0.conversationId == binding.conversationId }
        let signInID = binding.signInID ?? existing?.signInID
        let cardURL = binding.cardURL ?? existing?.cardURL
        let updated = ConversationAgentBinding(
            conversationId: binding.conversationId,
            agentID: binding.agentID,
            sessionID: binding.sessionID,
            contextID: binding.contextID,
            lastTaskID: binding.lastTaskID,
            cardURL: cardURL,
            signInID: signInID,
            updatedAt: revision
        )
        bindings.removeAll { $0.conversationId == binding.conversationId }
        bindings.append(updated)
    }
}

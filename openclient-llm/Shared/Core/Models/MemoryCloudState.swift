//
//  MemoryCloudState.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// What Memory Cloud knows about one memory beyond its content. No status means it is synced.
nonisolated enum MemoryCloudItemStatus: String, Codable, Sendable {
    /// Another LiteLLM user owns it, so only they can change it.
    case teammate
    /// LiteLLM refused a change because someone else owns the memory.
    case refused
    /// Another LiteLLM user, whose memories this key cannot read, already stores this memory.
    case conflict
    /// LiteLLM did not accept the content.
    case rejected
    /// The change has not reached the server yet. The next sync sends it.
    case pending

    var isLocked: Bool { self == .teammate || self == .refused }
}

/// A failure that concerns one memory, so the rest of the list can still sync.
nonisolated enum MemoryCloudItemError: LocalizedError, Equatable, Sendable {
    case locked
    case refused
    case conflict
    case rejected

    var status: MemoryCloudItemStatus {
        switch self {
        case .locked: .teammate
        case .refused: .refused
        case .conflict: .conflict
        case .rejected: .rejected
        }
    }

    var errorDescription: String? {
        switch self {
        case .locked:
            String(localized: "This memory belongs to a teammate. Only its owner can change it.")
        case .refused:
            String(localized: """
                This LiteLLM key is not allowed to change a memory in this namespace. \
                Shared memories can be changed only by their owner or a team admin.
                """)
        case .conflict:
            String(localized: "Another LiteLLM user already stores this memory.")
        case .rejected:
            String(localized: "LiteLLM did not accept this memory.")
        }
    }
}

/// Device-local companion of the memory list. It never leaves the device.
nonisolated struct MemoryCloudState: Codable, Equatable, Sendable {
    /// Identifies the server and key that `userId` was resolved for.
    var scope: String?
    var userId: String?
    var didLookUpUser = false
    /// Keyed by `MemoryItem.id`. String keys keep the encoded file stable.
    var statuses: [String: MemoryCloudItemStatus] = [:]

    subscript(id: UUID) -> MemoryCloudItemStatus? {
        get { statuses[id.uuidString] }
        set { statuses[id.uuidString] = newValue }
    }

    func ids(where isIncluded: (MemoryCloudItemStatus) -> Bool) -> Set<UUID> {
        Set(statuses.filter { isIncluded($0.value) }.compactMap { UUID(uuidString: $0.key) })
    }
}

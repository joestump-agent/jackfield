//
//  ConversationTarget.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - ConversationTarget

/// Where a conversation's next turn belongs. An agent id is the local id of an agent added in
/// Settings, not a server model id. A model's optional server id identifies its chat server;
/// nil means the primary server used by builds before server identities were persisted.
nonisolated enum ConversationTarget: Equatable, Sendable {
    case model(modelId: String, serverId: String?)
    case agent(agentID: String)
}

// MARK: - Conversation Target

nonisolated extension Conversation {
    /// Reserved model id prefix for an A2A agent chat. Chat servers never list this id, so an older
    /// build treats the chat as an unknown model instead of sending its transcript to a model server.
    static let agentModelIDPrefix = "a2a:"
    /// Legacy kagent chats keep their original reserved id until the one-shot store migration.
    static let kagentModelIDPrefix = "kagent:"
    /// Storage-only namespace for a model bound to an explicit server. The actual model id remains
    /// bare in memory and on requests; this encoded form keeps older builds from using the wrong server.
    static let serverModelIDPrefix = "server:"

    static func agentModelID(for agentID: String) -> String {
        "\(agentModelIDPrefix)\(agentID)"
    }

    static func kagentAgentModelID(for agentID: String) -> String {
        "\(kagentModelIDPrefix)\(agentID)"
    }

    var target: ConversationTarget {
        if let agentID = a2aAgentID {
            return .agent(agentID: agentID)
        }
        return .model(modelId: modelId, serverId: serverId)
    }

    var agentChatTarget: ConversationTarget? {
        guard case .agent = target else { return nil }
        return target
    }

    static func reservedIdentifier(in modelId: String, prefix: String) -> String? {
        guard modelId.hasPrefix(prefix) else { return nil }
        let identifier = modelId.dropFirst(prefix.count)
        return identifier.isEmpty ? nil : String(identifier)
    }
}

nonisolated extension ConversationIdentity {
    var isA2AChat: Bool {
        modelId.hasPrefix(Conversation.agentModelIDPrefix)
    }

    var isLegacyKagentChat: Bool {
        modelId.hasPrefix(Conversation.kagentModelIDPrefix)
    }

    /// Both the current A2A form and a not-yet-migrated kagent conversation are local agent chats.
    var isAgentChat: Bool {
        isA2AChat || isLegacyKagentChat
    }

    /// The id in either reserved agent form. Current A2A chats use this to resolve the local id
    /// saved by `A2AAgentStore`; a legacy id remains available until migration.
    var agentID: String? {
        a2aAgentID ?? legacyKagentAgentID
    }

    var a2aAgentID: String? {
        Conversation.reservedIdentifier(in: modelId, prefix: Conversation.agentModelIDPrefix)
    }

    var legacyKagentAgentID: String? {
        Conversation.reservedIdentifier(in: modelId, prefix: Conversation.kagentModelIDPrefix)
    }

    /// The target label available without loading an agent catalog. A legacy id includes its name;
    /// a current id is opaque, so widget and search snapshots use a generic, non-empty label.
    var agentName: String? {
        if isA2AChat {
            return String(localized: "Agent")
        }
        return legacyKagentAgentID?.split(separator: "/").last.map(String.init)
    }
}

// MARK: - Server Identity Storage

nonisolated extension Conversation {
    static func serverWireModelId(modelId: String, serverId: String) -> String {
        let encoded = Data(serverId.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(serverModelIDPrefix)\(encoded):\(modelId)"
    }

    static func decodeServerWireModelId(_ storedId: String) -> (modelId: String, serverId: String)? {
        guard storedId.hasPrefix(serverModelIDPrefix) else { return nil }
        let remainder = storedId.dropFirst(serverModelIDPrefix.count)
        guard let separator = remainder.firstIndex(of: ":") else { return nil }
        let encoded = String(remainder[..<separator])
        let modelId = String(remainder[remainder.index(after: separator)...])
        guard !modelId.isEmpty else { return nil }
        let base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padded = base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: padded),
              let serverId = String(data: data, encoding: .utf8),
              !serverId.isEmpty else { return nil }
        return (modelId, serverId)
    }
}

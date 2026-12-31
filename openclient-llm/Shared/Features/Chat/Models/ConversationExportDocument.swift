//
//  ConversationExportDocument.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

typealias ConversationBackupSnapshot = (
    conversations: [Conversation], organization: ConversationFolderSnapshot, agentBindings: [ConversationAgentBinding]
)

nonisolated struct ConversationExportDocument: Codable, Equatable, Sendable {
    // MARK: - Supporting Types

    nonisolated struct ExportedConversation: Codable, Equatable, Sendable {
        let conversation: Conversation
        let attachments: [ExportedAttachment]
    }

    nonisolated struct ExportedAttachment: Codable, Equatable, Sendable {
        let messageId: UUID
        let attachmentId: UUID
        let data: String
    }

    // MARK: - Properties

    /// Names the file format, not the app. Keep it so OpenClient and Jackfield can read each other's exports.
    static let formatIdentifier = "com.artcc.openclient-llm.conversations"
    static let currentVersion = 3
    static let legacyAgentBindingVersion = 2

    let format: String
    let version: Int
    let exportedAt: Date
    let conversations: [ExportedConversation]
    let folders: [ConversationFolder]?
    let memberships: [ConversationFolderMembership]?
    let agentBindings: [ConversationAgentBinding]?

    // MARK: - Init

    init(
        exportedAt: Date = Date(),
        conversations: [ExportedConversation],
        organization: ConversationFolderSnapshot? = nil,
        agentBindings: [ConversationAgentBinding]? = nil
    ) {
        // A backup names no sign-in, which is the server address and principal of the account it
        // came from: the device that imports it records its own for each session it sees.
        let exportedBindings = agentBindings.flatMap { $0.isEmpty ? nil : $0.map(Self.exported) }
        // A2A context bindings need version 3. Keep legacy kagent documents at version 2 and
        // documents without bindings at version 1 for the readers that already understand them.
        let agentConversationIDs = Set(conversations.filter { $0.conversation.isA2AChat }.map {
            $0.conversation.id
        })
        let hasA2ABindings = exportedBindings?.contains {
            agentConversationIDs.contains($0.conversationId)
        } == true
        let writtenVersion = hasA2ABindings
            ? Self.currentVersion
            : (exportedBindings == nil ? 1 : Self.legacyAgentBindingVersion)
        format = Self.formatIdentifier
        version = writtenVersion
        self.exportedAt = exportedAt
        self.conversations = conversations
        folders = organization.flatMap { $0.folders.isEmpty ? nil : $0.folders }
        memberships = organization.flatMap { $0.memberships.isEmpty ? nil : $0.memberships }
        self.agentBindings = exportedBindings
    }

    /// A binding as a document carries it: without the sign-in it was recorded under.
    private static func exported(_ binding: ConversationAgentBinding) -> ConversationAgentBinding {
        ConversationAgentBinding(
            conversationId: binding.conversationId,
            agentID: binding.agentID,
            sessionID: binding.sessionID,
            contextID: binding.contextID,
            lastTaskID: binding.lastTaskID,
            cardURL: binding.cardURL,
            updatedAt: binding.updatedAt
        )
    }
}

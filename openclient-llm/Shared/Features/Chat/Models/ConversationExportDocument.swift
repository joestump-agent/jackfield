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

struct ConversationExportDocument: Codable, Equatable, Sendable {
    // MARK: - Supporting Types

    struct ExportedConversation: Codable, Equatable, Sendable {
        let conversation: Conversation
        let attachments: [ExportedAttachment]
    }

    struct ExportedAttachment: Codable, Equatable, Sendable {
        let messageId: UUID
        let attachmentId: UUID
        let data: String
    }

    // MARK: - Properties

    /// Names the file format, not the app. Keep it so OpenClient and Jackfield can read each other's exports.
    static let formatIdentifier = "com.artcc.openclient-llm.conversations"
    static let currentVersion = 2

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
        format = Self.formatIdentifier
        version = Self.currentVersion
        self.exportedAt = exportedAt
        self.conversations = conversations
        folders = organization.flatMap { $0.folders.isEmpty ? nil : $0.folders }
        memberships = organization.flatMap { $0.memberships.isEmpty ? nil : $0.memberships }
        self.agentBindings = agentBindings.flatMap { $0.isEmpty ? nil : $0 }
    }
}

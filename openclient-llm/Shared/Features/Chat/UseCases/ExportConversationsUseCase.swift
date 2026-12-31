//
//  ExportConversationsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated protocol ExportConversationsUseCaseProtocol: Sendable {
    func execute(
        _ conversations: [Conversation], organization: ConversationFolderSnapshot?,
        agentBindings: [ConversationAgentBinding]?
    ) throws -> Data
}

nonisolated struct ExportConversationsUseCase: ExportConversationsUseCaseProtocol {
    // MARK: - Properties

    private let attachmentRepository: AttachmentRepositoryProtocol

    // MARK: - Init

    init(attachmentRepository: AttachmentRepositoryProtocol = AttachmentRepository()) {
        self.attachmentRepository = attachmentRepository
    }

    // MARK: - Execute

    func execute(
        _ conversations: [Conversation], organization: ConversationFolderSnapshot? = nil,
        agentBindings: [ConversationAgentBinding]? = nil
    ) throws -> Data {
        try conversations.forEach { try $0.validateContextMetadata() }
        let document = ConversationExportDocument(
            conversations: conversations.map(exportedConversation),
            organization: organization,
            agentBindings: agentBindings
        )
        return try Self.makeEncoder().encode(document)
    }

    /// The encoder of every exported document. `ConversationBackupWriter` writes the same bytes with it.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    // MARK: - Private

    private func exportedConversation(
        _ conversation: Conversation
    ) -> ConversationExportDocument.ExportedConversation {
        .init(conversation: conversation, attachments: exportedAttachments(for: conversation))
    }

    private func exportedAttachments(
        for conversation: Conversation
    ) -> [ConversationExportDocument.ExportedAttachment] {
        conversation.messages.flatMap { message in
            message.attachments.compactMap { attachment in
                guard let data = attachmentRepository.exportedData(for: attachment) else { return nil }
                return .init(
                    messageId: message.id,
                    attachmentId: attachment.id,
                    data: data.base64EncodedString()
                )
            }
        }
    }
}

extension AttachmentRepositoryProtocol {
    /// The bytes a document carries for `attachment`, or `nil` when they cannot be read, which leaves it out.
    nonisolated func exportedData(for attachment: ChatMessage.Attachment) -> Data? {
        if let transientData = attachment.transientData { return transientData }
        guard !attachment.fileRelativePath.isEmpty else { return nil }
        return try? load(attachment: attachment)
    }
}

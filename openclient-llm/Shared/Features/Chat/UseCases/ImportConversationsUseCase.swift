//
//  ImportConversationsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol ImportConversationsUseCaseProtocol: Sendable {
    /// Imports everything in the backup, or nothing when it is invalid or its task is cancelled in time. A cancellation
    /// that comes after the chats were stored changes nothing, and the import returns its result.
    @concurrent
    func execute(
        contentsOf file: URL, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> ImportConversationsResult
}

nonisolated struct ImportConversationsUseCase: ImportConversationsUseCaseProtocol {
    // MARK: - Properties

    private let saveConversationUseCase: SaveConversationUseCaseProtocol
    private let loadConversationsUseCase: LoadConversationsUseCaseProtocol

    // MARK: - Init

    @MainActor
    init(
        saveConversationUseCase: SaveConversationUseCaseProtocol = SaveConversationUseCase(),
        loadConversationsUseCase: LoadConversationsUseCaseProtocol = LoadConversationsUseCase()
    ) {
        self.saveConversationUseCase = saveConversationUseCase
        self.loadConversationsUseCase = loadConversationsUseCase
    }

    // MARK: - Execute

    /// `onProgress` follows the reading of the file, and ends at 1 before the chats are stored.
    @concurrent
    func execute(
        contentsOf file: URL, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> ImportConversationsResult {
        let document = try readDocument(at: file, onProgress: onProgress)
        try validate(document)
        onProgress(1)
        let conversationIds = makeConversationIds(for: document)
        let context = ImportContext(
            conversationIds: conversationIds,
            organization: try restoreOrganization(in: document, conversationIds: conversationIds),
            agentBindings: try restoreAgentBindings(in: document, conversationIds: conversationIds),
            messageIds: makeMessageIds(for: document),
            attachmentData: makeAttachmentData(for: document),
            tagColors: try await makeTagColors(for: document)
        )
        return try await importDocument(document, context: context)
    }
}

// MARK: - Private

private nonisolated extension ImportConversationsUseCase {
    nonisolated struct ImportContext {
        let conversationIds: [UUID: UUID]
        let organization: ConversationFolderSnapshot
        let agentBindings: [ConversationAgentBinding]
        let messageIds: [UUID: UUID]
        let attachmentData: AttachmentData
        let tagColors: [String: TagColor]
    }

    nonisolated struct RestoredConversation {
        let conversation: Conversation
        let attachments: [ChatMessage.Attachment]
        let skippedAttachmentCount: Int
    }

    nonisolated struct AttachmentRestoration {
        var saved: [ChatMessage.Attachment] = []
        var skippedCount = 0
    }

    /// Maps the file, so that its text does not take up memory next to the attachments read from it.
    func readDocument(
        at file: URL, onProgress: @escaping @Sendable (Double) -> Void
    ) throws -> ConversationImportDocument {
        let hasAccess = file.startAccessingSecurityScopedResource()
        defer {
            if hasAccess { file.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            throw ImportConversationsError.unreadableFile
        }
        return try decodeDocument(from: data, onProgress: onProgress)
    }

    func decodeDocument(
        from data: Data, onProgress: @escaping @Sendable (Double) -> Void
    ) throws -> ConversationImportDocument {
        do {
            let document = try ConversationImportDocument.read(data, onProgress: onProgress)
            guard document.format == ConversationExportDocument.formatIdentifier else {
                throw ImportConversationsError.unsupportedFormat
            }
            guard (1...ConversationExportDocument.currentVersion).contains(document.version) else {
                throw ImportConversationsError.unsupportedVersion
            }
            return document
        } catch let error as ImportConversationsError {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch {
            throw ImportConversationsError.invalidDocument
        }
    }

    func validate(_ document: ConversationImportDocument) throws {
        let conversationIds = document.conversations.map(\.conversation.id)
        guard Set(conversationIds).count == conversationIds.count else {
            throw ImportConversationsError.duplicateConversationIdentifier
        }
        let messageIds = document.conversations.flatMap { $0.conversation.messages.map(\.id) }
        guard Set(messageIds).count == messageIds.count else {
            throw ImportConversationsError.duplicateMessageIdentifier
        }
        do {
            try document.conversations.forEach { try $0.conversation.validateContextMetadata() }
        } catch {
            throw ImportConversationsError.invalidDocument
        }
        try validateAttachmentReferences(in: document)
    }

    func validateAttachmentReferences(in document: ConversationImportDocument) throws {
        var attachmentIds = [UUID: Set<UUID>]()
        for exportedConversation in document.conversations {
            for message in exportedConversation.conversation.messages {
                attachmentIds[message.id] = Set(message.attachments.map(\.id))
            }
        }
        var payloadIds = [UUID: Set<UUID>]()
        for exportedConversation in document.conversations {
            for attachment in exportedConversation.attachments {
                guard attachmentIds[attachment.messageId]?.contains(attachment.attachmentId) == true else {
                    throw ImportConversationsError.invalidAttachmentReference
                }
                guard payloadIds[attachment.messageId, default: []].insert(attachment.attachmentId).inserted else {
                    throw ImportConversationsError.duplicateAttachmentPayload
                }
            }
        }
    }

    func makeConversationIds(for document: ConversationImportDocument) -> [UUID: UUID] {
        Dictionary(uniqueKeysWithValues: document.conversations.map { exportedConversation in
            (exportedConversation.conversation.id, UUID())
        })
    }

    func restoreOrganization(
        in document: ConversationImportDocument,
        conversationIds: [UUID: UUID]
    ) throws -> ConversationFolderSnapshot {
        let now = Date()
        var folderIds = [UUID: UUID]()
        let folders = try (document.folders ?? []).map { folder in
            let name = folder.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, folderIds[folder.id] == nil else { throw ImportConversationsError.invalidDocument }
            let newId = UUID()
            folderIds[folder.id] = newId
            return ConversationFolder(id: newId, name: name, updatedAt: now)
        }
        var assigned = Set<UUID>()
        let memberships = try (document.memberships ?? []).map { membership in
            guard let conversationId = conversationIds[membership.conversationId],
                  assigned.insert(conversationId).inserted else { throw ImportConversationsError.invalidDocument }
            let folderId = try membership.folderId.map { source in
                guard let id = folderIds[source] else { throw ImportConversationsError.invalidDocument }
                return id
            }
            return ConversationFolderMembership(conversationId: conversationId, folderId: folderId, updatedAt: now)
        }
        return ConversationFolderSnapshot(folders: folders, memberships: memberships)
    }

    /// The document's bindings under the conversations' new ids. A backup carries no sign-in: the
    /// reconcile records the device's own the first time it sees each session.
    func restoreAgentBindings(
        in document: ConversationImportDocument,
        conversationIds: [UUID: UUID]
    ) throws -> [ConversationAgentBinding] {
        let now = Date()
        var assigned = Set<UUID>()
        return try (document.agentBindings ?? []).map { binding in
            guard let conversationId = conversationIds[binding.conversationId],
                  assigned.insert(conversationId).inserted,
                  !binding.agentID.isEmpty else { throw ImportConversationsError.invalidDocument }
            return ConversationAgentBinding(
                conversationId: conversationId,
                agentID: binding.agentID,
                sessionID: binding.sessionID,
                contextID: binding.contextID,
                lastTaskID: binding.lastTaskID,
                cardURL: binding.cardURL,
                updatedAt: now
            )
        }
    }

    func makeMessageIds(for document: ConversationImportDocument) -> [UUID: UUID] {
        Dictionary(uniqueKeysWithValues: document.conversations.flatMap { exportedConversation in
            exportedConversation.conversation.messages.map { ($0.id, UUID()) }
        })
    }

    func makeAttachmentData(for document: ConversationImportDocument) -> AttachmentData {
        document.conversations.reduce(into: [:]) { data, exportedConversation in
            for attachment in exportedConversation.attachments {
                data[attachment.messageId, default: [:]][attachment.attachmentId] = attachment.data
            }
        }
    }

    func makeTagColors(for document: ConversationImportDocument) async throws -> [String: TagColor] {
        guard !document.conversations.isEmpty else { return [:] }
        let importedTags = document.conversations.flatMap(\.conversation.tags)
        return (try await loadConversationsUseCase.execute().flatMap(\.tags) + importedTags)
            .reduce(into: [String: TagColor]()) { colors, tag in
                if colors[tag.name] == nil {
                    colors[tag.name] = tag.color
                }
            }
    }

    func importDocument(
        _ document: ConversationImportDocument,
        context: ImportContext
    ) async throws -> ImportConversationsResult {
        var restoredAttachmentCount = 0
        var skippedAttachmentCount = 0
        var restoredConversations: [Conversation] = []
        for exportedConversation in document.conversations {
            try Task.checkCancellation()
            let restored = try restoreConversation(exportedConversation.conversation, context: context)
            restoredConversations.append(restored.conversation)
            restoredAttachmentCount += restored.attachments.count
            skippedAttachmentCount += restored.skippedAttachmentCount
        }
        _ = try await saveConversationUseCase.executeImportBatch(
            restoredConversations,
            organization: context.organization,
            agentBindings: context.agentBindings
        )
        return ImportConversationsResult(
            importedConversationCount: restoredConversations.count,
            importedFolderCount: context.organization.folders.count,
            restoredAttachmentCount: restoredAttachmentCount,
            skippedAttachmentCount: skippedAttachmentCount
        )
    }

    func restoreConversation(
        _ conversation: Conversation,
        context: ImportContext
    ) throws -> RestoredConversation {
        guard let conversationId = context.conversationIds[conversation.id] else {
            throw ImportConversationsError.invalidDocument
        }
        var attachmentRestoration = AttachmentRestoration()
        let imageReferences = ImageReferences(conversation: conversation, attachmentData: context.attachmentData)
        let messages = try conversation.messages.map { message in
            try restoreMessage(
                message,
                context: context,
                imageReferences: imageReferences,
                attachmentRestoration: &attachmentRestoration
            )
        }
        return RestoredConversation(
            conversation: Conversation(
                id: conversationId,
                title: conversation.title,
                modelId: conversation.modelId,
                serverId: conversation.serverId,
                systemPrompt: conversation.systemPrompt,
                contextWindowTokens: conversation.contextWindowTokens,
                contextSummary: conversation.contextSummary.map { imageReferences.remapText($0) },
                contextSummaryCursorMessageId: remappedSummaryCursor(for: conversation, context: context),
                messages: messages,
                modelParameters: conversation.modelParameters,
                isPinned: conversation.isPinned,
                tags: conversation.tags.map {
                    ConversationTag(name: $0.name, color: context.tagColors[$0.name] ?? $0.color)
                },
                parentConversationId: conversation.parentConversationId.flatMap { context.conversationIds[$0] },
                branchedFromMessageId: conversation.branchedFromMessageId.flatMap { context.messageIds[$0] },
                createdAt: conversation.createdAt,
                updatedAt: Date()
            ),
            attachments: attachmentRestoration.saved,
            skippedAttachmentCount: attachmentRestoration.skippedCount
        )
    }

    func remappedSummaryCursor(for conversation: Conversation, context: ImportContext) -> UUID? {
        guard let cursor = conversation.contextSummaryCursorMessageId,
              conversation.messages.contains(where: { $0.id == cursor }) else { return nil }
        return context.messageIds[cursor]
    }

    func restoreMessage(
        _ message: ChatMessage,
        context: ImportContext,
        imageReferences: ImageReferences,
        attachmentRestoration: inout AttachmentRestoration
    ) throws -> ChatMessage {
        guard let messageId = context.messageIds[message.id] else {
            throw ImportConversationsError.invalidDocument
        }
        let attachments = restoreAttachments(
            message.attachments,
            messageId: message.id,
            context: context,
            imageReferences: imageReferences,
            attachmentRestoration: &attachmentRestoration
        )
        return ChatMessage(
            id: messageId,
            role: message.role,
            content: imageReferences.remapContent(of: message),
            reasoningContent: message.reasoningContent,
            timestamp: message.timestamp,
            attachments: attachments,
            tokenUsage: message.tokenUsage,
            webSearchResults: message.webSearchResults,
            toolCalls: message.role == .assistant
                ? message.toolCalls?.map { imageReferences.remapToolCall($0) } : message.toolCalls,
            toolCallId: message.toolCallId,
            toolName: message.toolName,
            isFavourite: message.isFavourite,
            imageGenerationAttempted: message.imageGenerationAttempted,
            imageOperationAttempted: message.imageOperationAttempted,
            responseInterruption: message.responseInterruption,
            generatedOnDevice: message.generatedOnDevice,
            agentSourceID: message.agentSourceID
        )
    }

    func restoreAttachments(
        _ attachments: [ChatMessage.Attachment],
        messageId: UUID,
        context: ImportContext,
        imageReferences: ImageReferences,
        attachmentRestoration: inout AttachmentRestoration
    ) -> [ChatMessage.Attachment] {
        attachments.compactMap { attachment in
            guard let data = context.attachmentData[messageId]?[attachment.id],
                  let attachmentId = imageReferences.attachmentId(for: attachment.id, messageId: messageId) else {
                attachmentRestoration.skippedCount += 1
                return nil
            }
            let importedAttachment = ChatMessage.Attachment(
                id: attachmentId,
                type: attachment.type,
                fileName: attachment.fileName,
                mimeType: attachment.mimeType,
                fileRelativePath: "",
                transientData: data
            )
            attachmentRestoration.saved.append(importedAttachment)
            return importedAttachment
        }
    }
}

private nonisolated enum ImportConversationsError: LocalizedError {
    case unreadableFile
    case invalidDocument
    case unsupportedFormat
    case unsupportedVersion
    case duplicateConversationIdentifier
    case duplicateMessageIdentifier
    case invalidAttachmentReference
    case duplicateAttachmentPayload

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            String(localized: "Unable to read the backup file.")
        case .invalidDocument:
            String(localized: "The backup file is invalid.")
        case .unsupportedFormat:
            String(localized: "This file is not a Jackfield backup.")
        case .unsupportedVersion:
            String(localized: "This backup version is not supported.")
        case .duplicateConversationIdentifier, .duplicateMessageIdentifier, .duplicateAttachmentPayload:
            String(localized: "The backup contains duplicate identifiers.")
        case .invalidAttachmentReference:
            String(localized: "The backup contains an invalid attachment reference.")
        }
    }
}

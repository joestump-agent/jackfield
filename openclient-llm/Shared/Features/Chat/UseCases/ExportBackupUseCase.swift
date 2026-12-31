//
//  ExportBackupUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol ExportBackupUseCaseProtocol: Sendable {
    /// Writes the backup of the whole library to a temporary file. The caller discards the file once it was saved.
    /// Nothing is left behind when the export fails or its task is cancelled.
    @concurrent
    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL
    nonisolated func discard(_ file: URL)
}

nonisolated struct ExportBackupUseCase: ExportBackupUseCaseProtocol {
    // MARK: - Properties

    static let fileName = "Jackfield-backup"

    private let loadConversationsUseCase: LoadConversationsUseCaseProtocol
    private let attachmentRepository: AttachmentRepositoryProtocol
    private let exportFileRepository: ConversationExportFileRepository

    // MARK: - Init

    @MainActor
    init(
        loadConversationsUseCase: LoadConversationsUseCaseProtocol = LoadConversationsUseCase(),
        attachmentRepository: AttachmentRepositoryProtocol = AttachmentRepository(),
        exportFileRepository: ConversationExportFileRepository = ConversationExportFileRepository()
    ) {
        self.loadConversationsUseCase = loadConversationsUseCase
        self.attachmentRepository = attachmentRepository
        self.exportFileRepository = exportFileRepository
    }

    // MARK: - Execute

    @concurrent
    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let (conversations, snapshot, bindings) = try await loadConversationsUseCase.executeForBackup()
        let conversationIds = Set(conversations.map(\.id))
        let folderIds = Set(snapshot.folders.map(\.id))
        let memberships = snapshot.memberships.compactMap { membership -> ConversationFolderMembership? in
            guard conversationIds.contains(membership.conversationId) else { return nil }
            return ConversationFolderMembership(
                conversationId: membership.conversationId,
                folderId: membership.folderId.flatMap { folderIds.contains($0) ? $0 : nil },
                updatedAt: membership.updatedAt
            )
        }
        let file = try exportFileRepository.makeFile(named: "\(Self.fileName).json")
        do {
            try ConversationBackupWriter(attachmentRepository: attachmentRepository).write(
                conversations,
                organization: ConversationFolderSnapshot(folders: snapshot.folders, memberships: memberships),
                agentBindings: bindings.filter { conversationIds.contains($0.conversationId) },
                to: file,
                onProgress: onProgress
            )
        } catch {
            exportFileRepository.remove(file)
            throw error
        }
        return file
    }

    func discard(_ file: URL) {
        exportFileRepository.remove(file)
    }
}

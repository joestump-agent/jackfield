//
//  ConversationListView+Actions.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import UniformTypeIdentifiers

extension ConversationListView {
    // MARK: - Actions

    func consumeImportResult() {
        guard importResult != nil else { return }
        viewModel.send(.importResultConsumed)
        appReviewManager.requestReview()
    }

    var availableTags: [ConversationTag] { viewModel.allTags }

    /// The rename and delete confirmations of the rows' swipe actions and context menus. They
    /// hang off the list itself, so they present wherever the drawer shows it: over the chat on
    /// iPhone, and in the sidebar on iPad and Mac.
    func conversationAlerts(_ content: some View) -> some View {
        content
            .alert(
                String(localized: "Rename Conversation"),
                isPresented: Binding(
                    get: { renamingConversation != nil },
                    set: { if !$0 { renamingConversation = nil } }
                )
            ) {
                TextField(String(localized: "Conversation name"), text: $renameText)
                Button(String(localized: "Cancel"), role: .cancel) {
                    renamingConversation = nil
                }
                Button(String(localized: "Save")) {
                    if let conversation = renamingConversation {
                        viewModel.send(.titleEdited(conversation.id, renameText))
                        renamingConversation = nil
                    }
                }
            } message: {
                Text(String(localized: "Enter a new name for this conversation."))
            }
            .alert(
                String(localized: "Delete Conversation"),
                isPresented: Binding(
                    get: { conversationToDelete != nil },
                    set: { if !$0 { conversationToDelete = nil } }
                )
            ) {
                Button(String(localized: "Cancel"), role: .cancel) {
                    conversationToDelete = nil
                }
                Button(String(localized: "Delete"), role: .destructive) {
                    if let conversation = conversationToDelete {
                        viewModel.send(.deleteConversation(conversation.id))
                        conversationToDelete = nil
                    }
                }
            } message: {
                Text(deleteConfirmationMessage)
            }
    }

    /// The delete confirmation's message. An agent chat's delete is local only — A2A has no call
    /// that deletes a context — so the agent's copy of the conversation stays; a model chat is just
    /// removed.
    var deleteConfirmationMessage: String {
        guard let conversation = conversationToDelete, conversation.isAgentChat else {
            return "Are you sure you want to delete this conversation? This action cannot be undone."
        }
        return "Are you sure you want to delete this conversation? The agent's copy stays with the agent."
    }

    /// What the More menu's Import and Export Backup end in: the count of what an import brought
    /// back, or a backup that could not be read or written.
    func backupAlerts(_ content: some View) -> some View {
        content
            .alert(
                String(localized: "Import Complete"),
                isPresented: Binding(
                    get: { importResult != nil },
                    set: { if !$0 { consumeImportResult() } }
                )
            ) {
                Button(String(localized: "OK")) {
                    consumeImportResult()
                }
            } message: {
                Text(importResultMessage)
            }
            .alert(
                String(localized: "Backup Error"),
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { viewModel.send(.errorMessageConsumed) } }
                )
            ) {
                Button(String(localized: "OK")) {
                    viewModel.send(.errorMessageConsumed)
                }
            } message: {
                Text(errorMessage ?? "")
            }
    }

    /// The system panels the More menu's Import Conversations and Export Backup open, and the progress of either. The
    /// export's panel opens when its file was written, or when the drawer shows again after that.
    func backupDocuments(_ content: some View) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ConversationBackupProgressView(viewModel: viewModel)
            }
            .fileImporter(
                isPresented: $isShowingBackupImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false,
                onCompletion: importBackup
            )
            .fileExporter(
                isPresented: $isShowingBackupExporter,
                document: backupFile.map(ConversationBackupFileDocument.init(file:)),
                contentTypes: [.json],
                defaultFilename: ExportBackupUseCase.fileName
            ) { result in
                switch result {
                case .success:
                    appReviewManager.requestReview()
                case .failure(let error):
                    if !isUserCancellation(error) {
                        viewModel.send(.backupExportWriteFailed)
                    }
                }
                viewModel.send(.backupFileConsumed)
            } onCancellation: {
                viewModel.send(.backupFileConsumed)
            }
            .onChange(of: backupFile, initial: true) { _, file in
                guard file != nil else { return }
                isShowingBackupExporter = true
            }
    }

    /// Edit Tags, opened from a row's context menu.
    func tagsSheet(_ content: some View) -> some View {
        content.sheet(item: $editingTagsConversation) { conversation in
            ConversationTagsView(
                conversationTitle: conversationTitle(conversation),
                existingTags: conversation.tags,
                availableTags: availableTags
            ) { tags in
                viewModel.send(.tagsUpdated(conversation.id, tags))
            }
        }
    }
}

//
//  ConversationProjectDialogs.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 23/11/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// A change to one project the drawer asks about before it is made.
enum ConversationProjectAction: Equatable {
    case create
    case rename(ConversationFolder)
    case delete(ConversationFolder)

    fileprivate var title: LocalizedStringKey {
        switch self {
        case .create: "New Project"
        case .rename: "Rename Project"
        case .delete: "Delete Project?"
        }
    }
}

extension View {
    /// The alerts that create, rename and delete a project, and the project issue banner.
    func conversationProjectDialogs(
        history: ConversationListViewModel,
        action: Binding<ConversationProjectAction?>,
        showsIssues: Bool = true,
        onCreateSubmitted: @escaping () -> Void = {}
    ) -> some View {
        modifier(ConversationProjectDialogs(
            history: history, action: action, showsIssues: showsIssues, onCreateSubmitted: onCreateSubmitted
        ))
    }
}

private struct ConversationProjectDialogs: ViewModifier {
    let history: ConversationListViewModel
    @Binding var action: ConversationProjectAction?
    let showsIssues: Bool
    let onCreateSubmitted: () -> Void

    @State private var draft: String?

    private var loaded: ConversationListViewModel.LoadedState? {
        history.loadedState
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if showsIssues, history.folderIssue != nil {
                    ConversationFolderIssueView(viewModel: history)
                        .padding(8)
                }
            }
            .alert(action?.title ?? "", isPresented: Binding(
                get: { action != nil },
                set: { if !$0 { action = nil } }
            ), presenting: action) { presented in
                switch presented {
                case .create, .rename:
                    namingFields(presented)
                case .delete(let folder):
                    Button("Delete Project", role: .destructive) { history.changeFolders(.delete(folder.id)) }
                        .disabled(history.isSavingFolderChange)
                }
                Button("Cancel", role: .cancel) {}
            } message: { presented in
                if case .delete(let folder) = presented {
                    let count = loaded?.folderIDs.values.count { $0 == folder.id } ?? 0
                    Text("Chats in “\(folder.name)”: \(count). Deleting this project keeps the chats in Unfiled.")
                }
            }
            .onChange(of: action) { draft = nil }
    }

    @ViewBuilder
    private func namingFields(_ presented: ConversationProjectAction) -> some View {
        let initialName: String = if case .rename(let folder) = presented { folder.name } else { "" }
        let name = Binding(get: { draft ?? initialName }, set: { draft = $0 })
        TextField("Project name", text: name)
        Button("Save") {
            let trimmed = name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            switch presented {
            case .create:
                if history.changeFolders(.create(trimmed)) != nil {
                    onCreateSubmitted()
                }
            case .rename(let folder):
                history.changeFolders(.rename(folder.id, trimmed))
            case .delete:
                break
            }
        }
        .disabled(name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  || history.isSavingFolderChange)
    }
}

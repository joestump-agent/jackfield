//
//  ConversationBackupProgressView.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// The export or import under way, with a way to stop it, under the history. It shows nothing while there is none.
///
/// A view of its own, so that a step of the progress does not draw the history again.
struct ConversationBackupProgressView: View {
    let viewModel: ConversationListViewModel

    var body: some View {
        if let activity = viewModel.backupActivity {
            HStack(spacing: 12) {
                ProgressView(value: viewModel.backupProgress) {
                    Text(title(of: activity))
                        .font(.subheadline)
                }
                .progressViewStyle(.linear)
                Button(role: .cancel) {
                    viewModel.send(.backupCancelled)
                } label: {
                    Text(String(localized: "Cancel"))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(viewModel.isCancellingBackup)
            }
            .padding(.horizontal, 16)
            .background(.bar)
        }
    }

    private func title(of activity: ConversationListViewModel.BackupActivity) -> String {
        if viewModel.isCancellingBackup { return String(localized: "Canceling...") }
        return switch activity {
        case .exporting: String(localized: "Exporting backup...")
        case .importing: String(localized: "Importing backup...")
        }
    }
}

#Preview("Exporting") {
    let viewModel = ConversationListViewModel(state: .loaded(.init()))
    viewModel.backupActivity = .exporting
    viewModel.backupProgress = 0.4
    return ConversationBackupProgressView(viewModel: viewModel)
        .frame(width: 320)
}

#Preview("Importing") {
    let viewModel = ConversationListViewModel(state: .loaded(.init()))
    viewModel.backupActivity = .importing
    return ConversationBackupProgressView(viewModel: viewModel)
        .frame(width: 320)
}

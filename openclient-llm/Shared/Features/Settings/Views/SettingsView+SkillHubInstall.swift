//
//  SettingsView+SkillHubInstall.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

extension SettingsView {
    @ViewBuilder
    func skillHubInstallSection(_ skill: SkillHubSkill, loadedState: SettingsViewModel.LoadedState) -> some View {
        Section {
            if !skill.hasStoredArchive {
                skillHubPointerRows(skill)
            } else if loadedState.isHubSkillInstalled(skill) {
                Label(String(localized: "Installed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                    // SwiftUI marks checkmark symbols as selected; this is a status.
                    .accessibilityRemoveTraits(.isSelected)
            } else {
                skillHubInstallButton(skill, loadedState: loadedState)
            }
            if let error = loadedState.hubInstallError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(String(localized: "Install"))
        } footer: {
            Text(skillHubInstallFooter(skill, loadedState: loadedState))
        }
    }

    @ViewBuilder
    private func skillHubPointerRows(_ skill: SkillHubSkill) -> some View {
        Label(
            String(localized: "This entry points to a source outside the Skill Hub, so it has no files to install."),
            systemImage: "arrow.triangle.branch"
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        if let reference = skill.sourceReference {
            LabeledContent(String(localized: "Source")) {
                Text(reference)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        if let address = skill.sourceRepositoryAddress {
            NavigationLink {
                skillRepositoryImportView(repositoryURL: address)
            } label: {
                Label(String(localized: "Import Skills from This Repository"), systemImage: "arrow.down.doc")
            }
        }
    }

    /// Publishing refreshes the catalog, so new entries show up when the person goes back.
    func skillRepositoryImportView(repositoryURL: String) -> some View {
        SkillRepositoryImportView(repositoryURL: repositoryURL) {
            viewModel.send(.fetchSkillHubTapped)
        }
    }

    @ViewBuilder
    private func skillHubInstallButton(
        _ skill: SkillHubSkill,
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        let isInstalling = loadedState.installingHubSkillNames.contains(skill.name)
        Button {
            viewModel.send(.skillHubInstallRequested(name: skill.name))
        } label: {
            HStack {
                if isInstalling {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.secondary)
                    Text(String(localized: "Installing..."))
                        .foregroundStyle(.secondary)
                } else {
                    Label(String(localized: "Install Skill"), systemImage: "arrow.down.circle")
                }
            }
        }
        .disabled(isInstalling)
    }

    private func skillHubInstallFooter(
        _ skill: SkillHubSkill,
        loadedState: SettingsViewModel.LoadedState
    ) -> String {
        if !skill.hasStoredArchive {
            return String(localized: """
                Your LiteLLM server keeps one skill in each Skill Hub entry. Importing the repository \
                publishes each of its skill folders as its own entry, which you can then install.
                """)
        }
        if loadedState.isHubSkillInstalled(skill) {
            return String(localized: "Turn this skill on in Manage Skills to use it in your chats.")
        }
        return String(localized: """
            Installing copies this skill to the skills on your server. Then turn it on in Manage Skills \
            to use it in your chats.
            """)
    }
}

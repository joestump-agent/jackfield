//
//  SkillRepositoryImportView.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// Lists the skills of a Git repository and publishes the chosen ones to the Skill Hub.
struct SkillRepositoryImportView: View {
    // MARK: - Properties

    @State private var viewModel: SkillRepositoryImportViewModel

    // MARK: - Init

    init(repositoryURL: String = "", onPublished: @escaping @MainActor () -> Void = {}) {
        _viewModel = State(initialValue: SkillRepositoryImportViewModel(
            repositoryURL: repositoryURL,
            onPublished: onPublished
        ))
    }

    // MARK: - View

    var body: some View {
        List {
            repositorySection
            findSection
            if let repository = viewModel.state.scannedRepository {
                skillsSection(repository: repository)
                if !viewModel.state.skills.isEmpty {
                    publishSection
                }
            }
        }
        .navigationTitle(String(localized: "Import from Repository"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - Repository

private extension SkillRepositoryImportView {
    var state: SkillRepositoryImportViewModel.State { viewModel.state }

    var repositorySection: some View {
        Section {
            TextField(
                String(localized: "Repository"),
                text: Binding(get: { state.repositoryURL }, set: { viewModel.send(.repositoryURLChanged($0)) }),
                prompt: Text(verbatim: "https://github.com/owner/repository")
            )
            .textContentType(.URL)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            #endif
            .onSubmit { viewModel.send(.findSkillsTapped) }
            if state.needsHostKind {
                Picker(
                    String(localized: "Host"),
                    selection: Binding(get: { state.hostKind }, set: { viewModel.send(.hostKindChanged($0)) })
                ) {
                    Text(String(localized: "Gitea or Forgejo")).tag(GitHostKind.gitea)
                    Text(String(localized: "GitLab")).tag(GitHostKind.gitlab)
                    Text(String(localized: "GitHub Enterprise")).tag(GitHostKind.github)
                }
            }
            TextField(
                String(localized: "Branch, tag, or commit"),
                text: Binding(get: { state.ref }, set: { viewModel.send(.refChanged($0)) }),
                prompt: Text(String(localized: "Default branch"))
            )
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            SecureField(
                String(localized: "Access token"),
                text: Binding(get: { state.accessToken }, set: { viewModel.send(.accessTokenChanged($0)) }),
                prompt: Text(String(localized: "Access token for a private repository"))
            )
        } header: {
            Text(String(localized: "Repository"))
        } footer: {
            Text(String(localized: """
                Jackfield downloads the repository from its host, not through your server. A read-only access token \
                is used for this download only and is not saved.
                """))
        }
        .disabled(!state.canEditRepository)
    }

    var findSection: some View {
        Section {
            Button {
                viewModel.send(.findSkillsTapped)
            } label: {
                if state.isFindingSkills {
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.secondary)
                        Text(String(localized: "Finding skills..."))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Label(String(localized: "Find Skills"), systemImage: "magnifyingglass")
                }
            }
            .disabled(!state.canFindSkills)
            if let error = state.findError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }
}

// MARK: - Skills

private extension SkillRepositoryImportView {
    func skillsSection(repository: String) -> some View {
        Section {
            if state.skills.isEmpty {
                Text(String(localized: "This repository has no SKILL.md files."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.skills) { skill in
                    skillRow(skill)
                }
            }
        } header: {
            HStack {
                Text(verbatim: repository)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                selectionButton
            }
        } footer: {
            if !state.skills.isEmpty {
                Text(state.skills.count == 1
                     ? String(localized: "1 skill found")
                     : String(localized: "\(state.skills.count) skills found"))
            }
        }
    }

    @ViewBuilder
    var selectionButton: some View {
        let selectable = state.selectableSkills
        if !selectable.isEmpty {
            let isAllSelected = selectable.allSatisfy { state.selectedPaths.contains($0.path) }
            Button(isAllSelected ? String(localized: "Deselect All") : String(localized: "Select All")) {
                viewModel.send(isAllSelected ? .deselectAllTapped : .selectAllTapped)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .textCase(nil)
            .disabled(state.isPublishing)
        }
    }

    func skillRow(_ skill: RepositorySkill) -> some View {
        let isSelected = state.selectedPaths.contains(skill.path)
        return Button {
            viewModel.send(.skillToggled(path: skill.path))
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: MCPDisplayText.sanitize(skill.displayName, fallback: skill.path, maximumLength: 120))
                        .font(.headline)
                    if let description = skill.manifest.description {
                        Text(verbatim: MCPDisplayText.sanitize(description, fallback: "", maximumLength: 400))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Text(verbatim: skill.path.isEmpty ? String(localized: "Repository root") : skill.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                    if let warning = warning(for: skill) {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    if let status = state.statuses[skill.path] {
                        statusLabel(status)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!skill.fitsSkillHub || state.isPublishing)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    func warning(for skill: RepositorySkill) -> String? {
        if !skill.fitsSkillHub {
            return String(localized: "Larger than the Skill Hub accepts: 10 MB packed, 1,000 files, or 10 MB per file.")
        }
        if !skill.manifest.hasValidName {
            return String(localized: "SKILL.md needs a name of lowercase letters, digits, and hyphens.")
        }
        if !skill.manifest.hasValidDescription {
            return String(localized: "SKILL.md needs a description of up to 1,024 characters.")
        }
        return nil
    }

    @ViewBuilder
    func statusLabel(_ status: SkillRepositoryImportViewModel.SkillStatus) -> some View {
        switch status {
        case .publishing:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(String(localized: "Publishing..."))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case .published:
            Label(String(localized: "Published to the Skill Hub"), systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
                // SwiftUI marks checkmark symbols as selected; this is a status.
                .accessibilityRemoveTraits(.isSelected)
        case .pendingReview:
            Label(String(localized: "Sent to an admin for review"), systemImage: "clock")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .alreadyInHub:
            Label(String(localized: "The Skill Hub already has a skill with this name"), systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }
}

// MARK: - Publish

private extension SkillRepositoryImportView {
    var publishSection: some View {
        Section {
            Button {
                viewModel.send(.publishTapped)
            } label: {
                if state.isPublishing {
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.secondary)
                        Text(String(localized: "Publishing..."))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Label(publishTitle, systemImage: "square.and.arrow.up")
                }
            }
            .disabled(!state.canPublish)
        } footer: {
            Text(String(localized: """
                Each skill becomes its own Skill Hub entry, named by its SKILL.md. A proxy admin key publishes \
                right away; other keys send each skill to an admin for review. To use a published skill in your \
                chats, install it from its Skill Hub page.
                """))
        }
    }

    var publishTitle: String {
        let count = state.selectedPaths.count
        return count == 1
            ? String(localized: "Publish 1 Skill")
            : String(localized: "Publish \(count) Skills")
    }
}

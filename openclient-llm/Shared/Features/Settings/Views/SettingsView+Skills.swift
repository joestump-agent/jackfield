//
//  SettingsView+Skills.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    func skillsSection(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Section {
            if loadedState.isLoadingSkills {
                loadingRow
            } else {
                skillsStatusRow(loadedState)
                skillsRefreshButton(loadedState)
                Button {
                    isShowingSkills = true
                } label: {
                    settingsDestinationLabel("Manage Skills", systemImage: "sparkles")
                }
                .buttonStyle(.plain)
                Button {
                    isShowingSkillHub = true
                } label: {
                    settingsDestinationLabel("Browse Skill Hub", systemImage: "books.vertical")
                }
                .buttonStyle(.plain)
                if let error = loadedState.skillsError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text(String(localized: "Skills"))
        } footer: {
            skillsSectionFooter(loadedState)
        }
    }

    @ViewBuilder
    func skillsStatusRow(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        if loadedState.availableSkills.isEmpty, loadedState.skillsError == nil {
            Label(
                String(localized: """
                    No skills loaded. Refresh to fetch them from your server, \
                    or upload a skill as a .zip archive.
                    """),
                systemImage: "sparkles"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
        } else if !loadedState.availableSkills.isEmpty {
            Label(
                availableSkillCountText(loadedState.availableSkills.count),
                systemImage: "sparkles"
            )
        }
    }

    func skillsRefreshButton(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Button {
            viewModel.send(.fetchSkillsTapped)
        } label: {
            HStack {
                if loadedState.isLoadingSkills {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.secondary)
                    Text(String(localized: "Loading..."))
                        .foregroundStyle(.secondary)
                } else {
                    Label(
                        loadedState.availableSkills.isEmpty
                            ? String(localized: "Load Skills")
                            : String(localized: "Refresh Skills"),
                        systemImage: "arrow.clockwise"
                    )
                }
            }
        }
        #if os(macOS)
        .buttonStyle(.bordered)
        #else
        .buttonStyle(.plain)
        #endif
        .disabled(loadedState.isLoadingSkills)
    }

    @ViewBuilder
    func skillsSheet(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        NavigationStack {
            skillsSheetList(loadedState)
                .navigationTitle(String(localized: "Skills"))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            viewModel.send(.fetchSkillsTapped)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel(String(localized: "Refresh"))
                        .disabled(loadedState.isLoadingSkills)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Done")) { isShowingSkills = false }
                    }
                }
                .fileImporter(
                    isPresented: $isShowingSkillFileImporter,
                    allowedContentTypes: [.zip],
                    allowsMultipleSelection: false
                ) { result in
                    handleSkillImportResult(result)
                }
                .alert(
                    String(localized: "Delete Skill"),
                    isPresented: Binding(
                        get: { skillPendingDeletion != nil },
                        set: { if !$0 { skillPendingDeletion = nil } }
                    ),
                    presenting: skillPendingDeletion
                ) { skill in
                    Button(String(localized: "Delete"), role: .destructive) {
                        viewModel.send(.skillDeleteRequested(skillId: skill.id))
                    }
                    Button(String(localized: "Cancel"), role: .cancel) {}
                } message: { skill in
                    Text(String(localized: """
                        This deletes “\(skill.displayName)” from your LiteLLM server for everyone who uses it. \
                        This action cannot be undone.
                        """))
                }
        }
    }

    @ViewBuilder
    func skillsSheetList(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        List {
            if loadedState.isLoadingSkills, loadedState.availableSkills.isEmpty {
                loadingRow
            } else {
                Section {
                    ForEach(loadedState.availableSkills) { skill in
                        skillRow(skill, loadedState: loadedState)
                    }
                } header: {
                    Text(String(localized: "Available Skills"))
                } footer: {
                    Text(String(localized: """
                        Enable a skill to attach it to new messages. Your LiteLLM server \
                        injects each enabled skill into the chat and runs its sandboxed code.
                        """))
                }
                Section {
                    skillsUploadRow(loadedState)
                } header: {
                    Text(String(localized: "Upload"))
                } footer: {
                    Text(String(localized: """
                        Upload a skill as a .zip archive whose single top-level folder \
                        contains SKILL.md at its root.
                        """))
                }
                if let error = loadedState.skillsError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
    }

    @ViewBuilder
    func skillRow(_ skill: SkillInfo, loadedState: SettingsViewModel.LoadedState) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(skill.displayName)
                    .font(.headline)
                if let description = skill.displayDescription {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            Toggle(isOn: Binding(
                get: { loadedState.enabledSkillIds.contains(skill.id) },
                set: { newValue in
                    viewModel.send(.skillToggled(skillId: skill.id, enabled: newValue))
                }
            )) {
                EmptyView()
            }
            .labelsHidden()
            Button {
                skillPendingDeletion = skill
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(String(localized: "Delete Skill"))
        }
    }

    @ViewBuilder
    func skillsUploadRow(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Button {
            isShowingSkillFileImporter = true
        } label: {
            HStack {
                if loadedState.isUploadingSkill {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.secondary)
                    Text(String(localized: "Uploading..."))
                        .foregroundStyle(.secondary)
                } else {
                    Label(String(localized: "Upload Skill"), systemImage: "square.and.arrow.up")
                }
            }
        }
        .disabled(loadedState.isUploadingSkill)
    }

    @ViewBuilder
    func skillsSectionFooter(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        if loadedState.isLoadingSkills {
            EmptyView()
        } else if loadedState.availableSkills.isEmpty {
            Text(String(localized: """
                Skills are folders with a SKILL.md that your LiteLLM server stores and \
                injects into chats. Enable a skill to attach it to new messages.
                """))
        } else {
            let enabled = loadedState.availableSkills.filter {
                loadedState.enabledSkillIds.contains($0.id)
            }.count
            Text(enabledSkillSummary(enabled: enabled, total: loadedState.availableSkills.count))
        }
    }

    func handleSkillImportResult(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let gotAccess = url.startAccessingSecurityScopedResource()
        defer {
            if gotAccess { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: url) else { return }
        viewModel.send(.skillUploadRequested(data: data, fileName: url.lastPathComponent))
    }

    func availableSkillCountText(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 skill available")
            : String(localized: "\(count) skills available")
    }

    func enabledSkillSummary(enabled: Int, total: Int) -> String {
        if total == 1 {
            return String(localized: "\(enabled) of 1 skill enabled.")
        }
        return String(localized: "\(enabled) of \(total) skills enabled.")
    }
}

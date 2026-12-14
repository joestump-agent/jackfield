//
//  SettingsView+SkillHub.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension SettingsView {
    @ViewBuilder
    func skillHubSheet(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        NavigationStack {
            skillHubList(loadedState)
                .navigationTitle(String(localized: "Skill Hub"))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            viewModel.send(.fetchSkillHubTapped)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel(String(localized: "Refresh"))
                        .disabled(loadedState.isLoadingHubSkills)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Done")) { isShowingSkillHub = false }
                    }
                }
                .navigationDestination(
                    item: Binding(
                        get: {
                            guard case .loaded(let currentState) = viewModel.state else {
                                return SkillHubSkill?.none
                            }
                            return currentState.selectedHubSkill
                        },
                        set: { (newValue: SkillHubSkill?) in
                            if newValue == nil { viewModel.send(.skillHubDetailDismissed) }
                        }
                    )
                ) { skill in
                    skillHubDetailView(skill, loadedState: loadedState)
                }
                .task {
                    guard case .loaded(let currentState) = viewModel.state else { return }
                    guard currentState.hubSkills.isEmpty, !currentState.isLoadingHubSkills else { return }
                    viewModel.send(.fetchSkillHubTapped)
                }
        }
    }

    @ViewBuilder
    func skillHubList(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        List {
            Section {
                skillHubSearchRow(loadedState)
                if !loadedState.hubTags.isEmpty {
                    skillHubTagFilterRow(loadedState)
                }
                skillHubSortRow(loadedState)
            }
            Section {
                if loadedState.isLoadingHubSkills, loadedState.hubSkills.isEmpty {
                    loadingRow
                } else if loadedState.hubSkills.isEmpty {
                    Text(String(localized: "No skills found. Adjust the search or refresh to try again."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(loadedState.hubSkills) { skill in
                        skillHubRow(skill)
                    }
                    if loadedState.hubNextOffset != nil {
                        skillHubLoadMoreRow(loadedState)
                    }
                }
            } header: {
                Text(String(localized: "Skills"))
            } footer: {
                skillHubCountFooter(loadedState)
            }
            if let error = loadedState.hubError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    @ViewBuilder
    func skillHubSearchRow(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        HStack {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(
                String(localized: "Search skills"),
                text: Binding(
                    get: { loadedState.hubQuery },
                    set: { viewModel.send(.skillHubQueryChanged($0)) }
                )
            )
            .textFieldStyle(.plain)
            .onSubmit {
                viewModel.send(.fetchSkillHubTapped)
            }
            if !loadedState.hubQuery.isEmpty {
                Button {
                    viewModel.send(.skillHubQueryChanged(""))
                    viewModel.send(.fetchSkillHubTapped)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Clear search"))
            }
        }
    }

    @ViewBuilder
    func skillHubTagFilterRow(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(loadedState.hubTags, id: \.self) { tag in
                    let isSelected = loadedState.hubSelectedTag == tag
                    Button {
                        viewModel.send(.skillHubTagChanged(tag))
                    } label: {
                        Text(tag)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    func skillHubSortRow(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        HStack {
            Picker(
                String(localized: "Sort by"),
                selection: Binding(
                    get: { loadedState.hubSortBy },
                    set: { newValue in
                        viewModel.send(.skillHubSortChanged(field: newValue, order: loadedState.hubSortOrder))
                    }
                )
            ) {
                ForEach(SkillHubSortField.allCases, id: \.self) { field in
                    Text(skillHubSortFieldLabel(field)).tag(field)
                }
            }
            .pickerStyle(.menu)
            Button {
                let nextOrder: SkillHubSortOrder = loadedState.hubSortOrder == .asc ? .desc : .asc
                viewModel.send(.skillHubSortChanged(field: loadedState.hubSortBy, order: nextOrder))
            } label: {
                Image(systemName: loadedState.hubSortOrder == .asc ? "arrow.up" : "arrow.down")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(
                loadedState.hubSortOrder == .asc
                    ? String(localized: "Sort ascending")
                    : String(localized: "Sort descending")
            )
        }
    }

    @ViewBuilder
    func skillHubRow(_ skill: SkillHubSkill) -> some View {
        Button {
            viewModel.send(.skillHubSkillSelected(name: skill.name))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(skill.displayName)
                        .font(.headline)
                    Spacer()
                    if skill.securityScanPassed {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .accessibilityLabel(String(localized: "Security scan passed"))
                    }
                }
                if let description = skill.displayDescription {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 8) {
                    if let version = skill.version, !version.isEmpty {
                        Text("v\(version)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let author = skill.author?.name, !author.isEmpty {
                        Text(author)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let downloads = skill.downloadCount {
                        Text(skillHubDownloadCountText(downloads))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if let visibility = skill.visibility, !visibility.isEmpty {
                        Text(visibility.capitalized)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func skillHubLoadMoreRow(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Button {
            viewModel.send(.loadMoreSkillHubTapped)
        } label: {
            HStack {
                if loadedState.isLoadingHubSkills {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.secondary)
                    Text(String(localized: "Loading..."))
                        .foregroundStyle(.secondary)
                } else {
                    Text(String(localized: "Load more"))
                }
            }
        }
        .disabled(loadedState.isLoadingHubSkills)
    }

    @ViewBuilder
    func skillHubDetailView(_ skill: SkillHubSkill, loadedState: SettingsViewModel.LoadedState) -> some View {
        List {
            Section {
                skillHubMetadataRows(skill)
            } header: {
                Text(String(localized: "Details"))
            }
            Section {
                if let keywords = skill.keywords, !keywords.isEmpty {
                    Text(keywords.joined(separator: ", "))
                        .font(.subheadline)
                } else {
                    Text(String(localized: "No keywords"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(String(localized: "Keywords"))
            }
            Section {
                if loadedState.isLoadingHubSkillContent {
                    loadingRow
                } else if let error = loadedState.hubContentError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if let content = loadedState.hubSkillContent, !content.isEmpty {
                    SkillHubMarkdownContentView(content: content)
                } else {
                    Text(String(localized: "No SKILL.md content available."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(String(localized: "SKILL.md"))
            }
        }
        .navigationTitle(skill.displayName)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    func skillHubMetadataRows(_ skill: SkillHubSkill) -> some View {
        skillHubIdentityMetadataRows(skill)
        skillHubStatusMetadataRows(skill)
    }

    @ViewBuilder
    private func skillHubIdentityMetadataRows(_ skill: SkillHubSkill) -> some View {
        if let version = skill.version, !version.isEmpty {
            LabeledContent(String(localized: "Version"), value: version)
        }
        if let author = skill.author {
            LabeledContent(String(localized: "Author")) {
                if let email = author.email, !email.isEmpty {
                    Text("\(author.name) <\(email)>")
                } else {
                    Text(author.name)
                }
            }
        }
        if let category = skill.category, !category.isEmpty {
            LabeledContent(String(localized: "Category"), value: category)
        }
        if let domain = skill.domain, !domain.isEmpty {
            LabeledContent(String(localized: "Domain"), value: domain)
        }
        if let namespace = skill.namespace, !namespace.isEmpty {
            LabeledContent(String(localized: "Namespace"), value: namespace)
        }
    }

    @ViewBuilder
    private func skillHubStatusMetadataRows(_ skill: SkillHubSkill) -> some View {
        if let downloads = skill.downloadCount {
            LabeledContent(String(localized: "Downloads"), value: downloads, format: .number)
        }
        if let visibility = skill.visibility, !visibility.isEmpty {
            LabeledContent(String(localized: "Visibility"), value: visibility.capitalized)
        }
        LabeledContent(String(localized: "Security scan")) {
            Text(
                skill.securityScanPassed
                    ? String(localized: "Passed")
                    : String(localized: "Not passed")
            )
        }
        if let createdAt = skill.createdAt, !createdAt.isEmpty {
            LabeledContent(String(localized: "Created"), value: skillHubFormattedTimestamp(createdAt))
        }
        if let updatedAt = skill.updatedAt, !updatedAt.isEmpty {
            LabeledContent(String(localized: "Updated"), value: skillHubFormattedTimestamp(updatedAt))
        }
        if let importSource = skill.importSource {
            LabeledContent(String(localized: "Imported from")) {
                Text(importSource.url)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        if let homepage = skill.homepage, let url = URL(string: homepage) {
            LabeledContent(String(localized: "Homepage")) {
                Link(homepage, destination: url)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    func skillHubSortFieldLabel(_ field: SkillHubSortField) -> String {
        switch field {
        case .name: return String(localized: "Name")
        case .downloadCount: return String(localized: "Downloads")
        case .updatedAt: return String(localized: "Updated")
        case .createdAt: return String(localized: "Created")
        case .createdBy: return String(localized: "Creator")
        case .publishedBy: return String(localized: "Publisher")
        case .approvedBy: return String(localized: "Approver")
        case .securityScanPassed: return String(localized: "Security scan")
        }
    }

    func skillHubDownloadCountText(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 download")
            : String(localized: "\(count) downloads")
    }

    func skillHubCountFooter(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Group {
            if loadedState.hubTotalCount == 0 {
                EmptyView()
            } else if loadedState.hubSkills.count >= loadedState.hubTotalCount {
                Text(loadedState.hubTotalCount == 1
                     ? String(localized: "1 skill")
                     : String(localized: "\(loadedState.hubTotalCount) skills"))
            } else {
                Text(String(localized: "Showing \(loadedState.hubSkills.count) of \(loadedState.hubTotalCount) skills"))
            }
        }
    }

    func skillHubFormattedTimestamp(_ value: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = formatter.date(from: value)
        if date == nil {
            formatter.formatOptions = [.withInternetDateTime]
            date = formatter.date(from: value)
        }
        guard let date else { return value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

// MARK: - SKILL.md content rendering

private struct SkillHubMarkdownContentView: View {
    let content: String

    @State private var renderedMarkdown: RenderedMarkdown?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let renderedMarkdown {
                ForEach(Array(renderedMarkdown.blocks.enumerated()), id: \.offset) { _, block in
                    skillHubMarkdownBlockRow(block, renderedMarkdown: renderedMarkdown)
                }
                if !renderedMarkdown.footnotes.isEmpty {
                    MarkdownFootnotesView(
                        footnotes: renderedMarkdown.footnotes,
                        inlineContent: renderedMarkdown.inlineContent
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .task(id: content) {
            renderedMarkdown = await MarkdownParser.renderConcurrently(content)
        }
    }

    @ViewBuilder
    private func skillHubMarkdownBlockRow(
        _ block: MessageBlock,
        renderedMarkdown: RenderedMarkdown
    ) -> some View {
        switch block {
        case .text(let text):
            MarkdownInlineText(renderedMarkdown.attributedString(for: text))
        case .heading(let text, let level):
            MarkdownInlineText(renderedMarkdown.attributedString(for: text))
                .font(skillHubHeadingFont(level))
                .fontWeight(.semibold)
        case .codeBlock(let code, let language):
            CodeBlockView(code: code, language: language)
        case .blockquote(let text):
            BlockquoteView(content: text, inlineContent: renderedMarkdown.inlineContent)
        default:
            skillHubMarkdownExtendedBlockRow(block, renderedMarkdown: renderedMarkdown)
        }
    }

    @ViewBuilder
    private func skillHubMarkdownExtendedBlockRow(
        _ block: MessageBlock,
        renderedMarkdown: RenderedMarkdown
    ) -> some View {
        switch block {
        case .unorderedList(let items):
            BulletedListView(items: items, inlineContent: renderedMarkdown.inlineContent)
        case .orderedList(let items):
            NumberedListView(items: items, inlineContent: renderedMarkdown.inlineContent)
        case .horizontalRule:
            HorizontalRuleView()
        case .table(let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows, inlineContent: renderedMarkdown.inlineContent)
        case .taskList(let items):
            TaskListView(items: items, inlineContent: renderedMarkdown.inlineContent)
        case .image(let alt, let url):
            MarkdownImageView(alt: alt, urlString: url)
        case .footnote:
            EmptyView()
        case .text, .heading, .codeBlock, .blockquote:
            EmptyView()
        }
    }

    private func skillHubHeadingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title2
        case 2: .title3
        case 3: .headline
        default: .subheadline
        }
    }
}

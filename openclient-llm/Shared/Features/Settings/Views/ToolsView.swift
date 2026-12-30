//
//  ToolsView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 11/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

struct ToolsView: View {
    // MARK: - Properties

    @State private var viewModel = ToolsViewModel()
    @Environment(\.dismiss) private var dismiss

    // MARK: - View

    var body: some View {
        NavigationStack {
            Group {
                switch viewModel.state {
                case .loading:
                    ProgressView()
                        .accessibilityLabel(String(localized: "Loading tools..."))
                        .tint(.secondary)
                case .loaded(let loadedState):
                    toolsList(loadedState)
                }
            }
            .navigationTitle(String(localized: "Tools"))
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done")) { dismiss() }
                }
            }
        }
        .task { viewModel.send(.viewAppeared) }
        .onReceive(NotificationCenter.default.publisher(for: .builtInToolSettingsDidChange)) { _ in
            viewModel.send(.viewAppeared)
        }
    }
}

// MARK: - Private

private extension ToolsView {
    var sortedTools: [BuiltInTool] {
        BuiltInTool.supportedCases.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    func toolsList(_ state: ToolsViewModel.LoadedState) -> some View {
        List {
            Section {
                ForEach(sortedTools) { tool in
                    toolRow(
                        tool,
                        isEnabled: state.enabledTools.contains(tool),
                        permission: state.toolPermissions[tool] ?? tool.defaultPermission
                    )
                }
            } footer: {
                Text(String(localized: """
                    Choose which Jackfield tools the assistant can use. \
                    Tools require a model that supports tool calling. \
                    Image tools may make additional model requests. \
                    Read-only tools run without asking; tools that change data ask first unless set to Always Allow.
                    """))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            }
            if state.isCodingToolsSupported {
                codingToolsSection
            }
        }
    }

    var codingToolsSection: some View {
        Section {
            Text(String(localized: "Attach a folder to a chat before its first message to use the coding tools in it."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } header: {
            Text(String(localized: "Coding Tools"))
        } footer: {
            Text(String(localized: """
                Coding tools let the assistant run commands and edit files on this Mac. \
                They are offered to a chat once a folder is attached to it, through the attachment menu in the chat's composer. \
                File tools stay inside the attached folder. \
                bash runs commands with your account's access in a login shell, so everything your shell profile \
                makes available is available to a command, and whatever a command prints goes to the chat server. \
                Commands and file changes ask before they run, unless you set the tool to Always Allow.
                """))
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    func toolRow(_ tool: BuiltInTool, isEnabled: Bool, permission: MCPToolPermission) -> some View {
        VStack(alignment: .leading, spacing: 7.5) {
            Text(tool.displayName)
                .font(.headline)
                .foregroundStyle(isEnabled ? .primary : .secondary)
            Text(tool.description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text(verbatim: tool.rawValue)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
                Toggle(String(localized: "Use \(tool.displayName)"), isOn: Binding(
                    get: { isEnabled },
                    set: { viewModel.send(.toolToggled(tool, enabled: $0)) }
                ))
                .labelsHidden()
            }
            if isEnabled {
                HStack(spacing: 6) {
                    Text(String(localized: "Permission"))
                        .font(.subheadline)
                    Spacer()
                    Picker(
                        String(localized: "Permission"),
                        selection: Binding(
                            get: { permission },
                            set: { viewModel.send(.toolPermissionChanged(tool, permission: $0)) }
                        )
                    ) {
                        ForEach(MCPToolPermission.allCases, id: \.self) { option in
                            Label(option.title, systemImage: option.systemImage)
                                .tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(String(localized: "\(tool.displayName) permission"))
                }
            }
        }
        .padding(.horizontal, 4)
#if os(macOS)
        .padding(.vertical, 8)
#else
        .padding(.vertical, 6)
#endif
    }
}

#Preview {
    ToolsView()
}

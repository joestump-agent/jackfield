//
//  SettingsView+PersonalMCP.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - Personal MCPs

extension SettingsView {
    func personalMCPServersSection(
        _ loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        Section {
            if loadedState.personalMCPServers.isEmpty {
                Text(String(localized: """
                    No personal MCP servers yet. Add one to connect directly to an MCP server \
                    without LiteLLM.
                    """))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            } else {
                ForEach(loadedState.personalMCPServers) { server in
                    Button {
                        viewModel.send(.personalMCPServerEditorOpened(server.id))
                    } label: {
                        personalMCPServerRow(server, loadedState: loadedState)
                    }
                    .buttonStyle(.plain)
                }
            }
            Button {
                viewModel.send(.personalMCPServerEditorOpened(nil))
            } label: {
                Label(String(localized: "Add Server"), systemImage: "plus")
            }
#if os(macOS)
            .buttonStyle(.bordered)
#else
            .buttonStyle(.plain)
#endif
        } header: {
            Text(String(localized: "Personal MCPs"))
        } footer: {
            Text(String(localized: """
                Connect directly to MCP servers. Server settings sync when iCloud sync is on; \
                credentials stay on this device.
                """))
        }
    }

    func personalMCPServerRow(
        _ server: MCPServerConfiguration,
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        let serverTools = loadedState.toolsForServer(server.id.uuidString)
        let isServerAvailable = !loadedState.failedMCPServerIds.contains(server.id.uuidString)
        let enabled = serverTools.filter {
            isServerAvailable && $0.isInputSchemaSupported
                && loadedState.enabledMCPToolIds.contains($0.id)
        }.count
        return HStack {
            MCPServerIconView(reference: server.iconReference)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.displayName)
                    .font(.headline)
                Text(server.url)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if isServerAvailable {
                Text("\(enabled)/\(serverTools.count)")
                    .accessibilityLabel(Text("\(enabled) of \(serverTools.count) tools enabled"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label(String(localized: "Unavailable"), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }

    // MARK: - Editor

    @ViewBuilder
    var personalMCPServerEditorContent: some View {
        if case .loaded(let loadedState) = viewModel.state,
           let draft = loadedState.personalMCPServerDraft {
            personalMCPServerEditor(draft: draft, loadedState: loadedState)
#if os(macOS)
                .frame(width: 700, height: 560)
#endif
        }
    }

    func personalMCPServerEditor(
        draft: PersonalMCPServerDraft,
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        NavigationStack {
            Form {
                personalMCPServerServerSection(draft: draft)
                personalMCPServerIconSection(draft: draft)
                personalMCPServerConnectionSection(draft: draft)
                personalMCPServerActionsSection(draft: draft, loadedState: loadedState)
            }
            .navigationTitle(
                draft.isNew
                ? String(localized: "Add MCP Server")
                : String(localized: "Edit MCP Server")
            )
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
#else
            .formStyle(.grouped)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) {
                        viewModel.send(.personalMCPServerEditorCancelled)
                    }
                }
            }
        }
    }

    func personalMCPServerServerSection(draft: PersonalMCPServerDraft) -> some View {
        Section {
            LabeledContent("Name") {
                TextField(String(localized: "Display Name"), text: Binding(
                    get: { draft.displayName },
                    set: { viewModel.send(.personalMCPServerDisplayNameChanged($0)) }
                ))
                .labelsHidden()
                .accessibilityLabel(String(localized: "Display Name"))
#if os(iOS)
                .textInputAutocapitalization(.words)
#endif
            }
            LabeledContent("URL") {
                TextField(String(localized: "Server URL"), text: Binding(
                    get: { draft.url },
                    set: { viewModel.send(.personalMCPServerURLChanged($0)) }
                ))
                .labelsHidden()
                .accessibilityLabel(String(localized: "Server URL"))
                .textContentType(.URL)
                .autocorrectionDisabled()
#if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
#endif
            }
        } header: {
            Text(String(localized: "Server"))
        }
    }

    func personalMCPServerIconSection(draft: PersonalMCPServerDraft) -> some View {
        Section {
            Picker("Icon Source", selection: Binding(
                get: { draft.iconSource },
                set: { viewModel.send(.personalMCPServerIconSourceChanged($0)) }
            )) {
                ForEach(MCPServerIconSource.allCases, id: \.self) { source in
                    Text(source.title).tag(source)
                }
            }
            if draft.iconSource != .off {
                LabeledContent("Icon Name") {
                    TextField(
                        String(localized: "Icon Name"),
                        text: Binding(
                            get: { draft.iconName },
                            set: { viewModel.send(.personalMCPServerIconNameChanged($0)) }
                        ),
                        prompt: Text(String(localized: "Same as the server name"))
                    )
                    .labelsHidden()
                    .accessibilityLabel(String(localized: "Icon Name"))
                    .autocorrectionDisabled()
#if os(iOS)
                    .textInputAutocapitalization(.never)
#endif
                }
            }
        } header: {
            Text(String(localized: "Icon"))
        } footer: {
            Text(String(localized: """
                Icons are matched by server name on Simple Icons or selfh.st Icons, \
                and downloaded from their public CDNs.
                """))
        }
    }

    func personalMCPServerConnectionSection(draft: PersonalMCPServerDraft) -> some View {
        Section {
            Picker("Transport", selection: Binding(
                get: { draft.transport },
                set: { viewModel.send(.personalMCPServerTransportChanged($0)) }
            )) {
                ForEach(MCPServerTransport.allCases, id: \.self) { transport in
                    Text(transport.title).tag(transport)
                }
            }
            Picker("Authentication", selection: Binding(
                get: { draft.authType },
                set: { viewModel.send(.personalMCPServerAuthTypeChanged($0)) }
            )) {
                ForEach(MCPServerAuthType.allCases, id: \.self) { authType in
                    Text(authType.title).tag(authType)
                }
            }
            if draft.authType == .bearerToken {
                personalBearerTokenField(draft: draft)
            }
            if draft.authType == .oauth {
                personalOAuthStatusRow(draft: draft)
            }
        } header: {
            Text(String(localized: "Connection"))
        } footer: {
            Text(draft.transport.detail)
        }
    }

    func personalMCPServerActionsSection(
        draft: PersonalMCPServerDraft,
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        Section {
            personalMCPServerTestButton(loadedState: loadedState)
            personalMCPServerConnectionStatusRow(loadedState: loadedState)
            if let error = loadedState.personalMCPServerError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                personalMCPServerSaveButton()
                Spacer()
                if !draft.isNew {
                    personalMCPServerDeleteButton()
                }
            }
        }
    }

    func personalBearerTokenField(draft: PersonalMCPServerDraft) -> some View {
        LabeledContent("Bearer Token") {
            HStack {
                Group {
                    if isPersonalBearerTokenVisible {
                        TextField(String(localized: "Bearer Token"), text: Binding(
                            get: { draft.bearerToken },
                            set: { viewModel.send(.personalMCPServerBearerTokenChanged($0)) }
                        ))
                    } else {
                        SecureField(String(localized: "Bearer Token"), text: Binding(
                            get: { draft.bearerToken },
                            set: { viewModel.send(.personalMCPServerBearerTokenChanged($0)) }
                        ))
                    }
                }
                .labelsHidden()
                .accessibilityLabel(String(localized: "Bearer Token"))

                Button {
                    isPersonalBearerTokenVisible.toggle()
                } label: {
                    Image(systemName: isPersonalBearerTokenVisible ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
#if os(macOS)
                .buttonStyle(.borderless)
                .controlSize(.small)
#else
                .buttonStyle(.plain)
#endif
                .accessibilityLabel(
                    isPersonalBearerTokenVisible
                    ? String(localized: "Hide Bearer Token")
                    : String(localized: "Show Bearer Token")
                )
            }
        }
    }

    func personalOAuthStatusRow(draft: PersonalMCPServerDraft) -> some View {
        HStack {
            Label(
                draft.isOAuthSignedIn
                ? String(localized: "Signed in")
                : String(localized: "Not signed in"),
                systemImage: draft.isOAuthSignedIn ? "checkmark.circle.fill" : "person.crop.circle"
            )
            .foregroundStyle(draft.isOAuthSignedIn ? .green : .secondary)
            Spacer()
            Button {
                if draft.isOAuthSignedIn {
                    viewModel.send(.personalMCPServerOAuthSignOutTapped)
                } else {
                    viewModel.send(.personalMCPServerOAuthSignInTapped)
                }
            } label: {
                Text(draft.isOAuthSignedIn ? String(localized: "Sign Out") : String(localized: "Sign In"))
            }
#if os(macOS)
            .buttonStyle(.borderless)
#else
            .buttonStyle(.plain)
#endif
        }
    }

    func personalMCPServerTestButton(
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        Button {
            viewModel.send(.personalMCPServerTestConnectionTapped)
        } label: {
            HStack(spacing: 8) {
                if loadedState.personalMCPServerConnectionStatus == .testing {
                    ProgressView()
                        .tint(.secondary)
                        .controlSize(.small)
                }
                Text(
                    loadedState.personalMCPServerConnectionStatus == .testing
                    ? String(localized: "Testing...")
                    : String(localized: "Test Connection")
                )
            }
        }
        .disabled(loadedState.personalMCPServerConnectionStatus == .testing)
#if os(macOS)
        .buttonStyle(.bordered)
#else
        .buttonStyle(.automatic)
        .tint(.primary)
#endif
    }

    @ViewBuilder
    func personalMCPServerConnectionStatusRow(
        loadedState: SettingsViewModel.LoadedState
    ) -> some View {
        switch loadedState.personalMCPServerConnectionStatus {
        case .idle, .testing:
            EmptyView()
        case .success:
            Label(String(localized: "Connection successful"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failure(let message):
            Label(message, systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }

    func personalMCPServerSaveButton() -> some View {
        Button {
            viewModel.send(.personalMCPServerSaved)
        } label: {
            Text(String(localized: "Save"))
        }
#if os(macOS)
        .buttonStyle(.borderedProminent)
#else
        .buttonStyle(.automatic)
        .tint(.primary)
#endif
    }

    func personalMCPServerDeleteButton() -> some View {
        Button(role: .destructive) {
            viewModel.send(.personalMCPServerDeleted)
        } label: {
            Text(String(localized: "Delete"))
        }
#if os(macOS)
        .buttonStyle(.bordered)
#else
        .buttonStyle(.automatic)
#endif
    }
}

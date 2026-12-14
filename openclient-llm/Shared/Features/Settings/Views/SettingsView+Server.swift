//
//  SettingsView+Server.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - Server

extension SettingsView {
    func serverSection(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Section {
            serverURLField()
            apiKeyField()
            Button {
                focusedField = nil
                viewModel.send(.advancedServerSettingsOpened)
                isShowingAdvancedServerSettings = true
            } label: {
                settingsDestinationLabel("Advanced", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.plain)
            connectionStatusView(loadedState.connectionStatus)
            if let error = loadedState.serverPersistenceError {
                SettingsPersistenceErrorView(message: error, attempt: loadedState.serverPersistenceFailureCount)
            }
            testConnectionButton(loadedState)
            saveServerButton(loadedState)
        } header: {
            Text(String(localized: "Server"))
        } footer: {
            if loadedState.showLiteLLMHint {
                Label(liteLLMHintText, systemImage: "info.circle").foregroundStyle(.secondary)
            }
            Text(String(localized: "Add /v1 to the URL for a model server such as Ollama. Leave it out for LiteLLM."))
        }
    }

    func memoryCloudSection(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { loadedState.isMemoryCloudSyncEnabled },
                set: { viewModel.send(.memoryCloudSyncToggled($0)) }
            )) {
                Label(String(localized: "Sync memory to LiteLLM"), systemImage: "cloud")
            }
            .disabled(!loadedState.canToggleMemoryCloud)

            memoryCloudNamespaceField(loadedState)
            memoryCloudMessages(loadedState)
        } header: {
            Text(String(localized: "Memory Cloud"))
        } footer: {
            Text(String(localized: """
                Mirrors your memories to your LiteLLM server so they follow you across devices and \
                can be shared between teams. Entries live under openclient:{namespace}: on the server.
                """))
        }
    }
}

// MARK: - Private

private extension SettingsView {
    @ViewBuilder
    func memoryCloudNamespaceField(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        if loadedState.isLiteLLMServer || loadedState.isMemoryCloudSyncEnabled {
            LabeledContent(String(localized: "Memory namespace")) {
                TextField(String(localized: "Memory namespace"), text: Binding(
                    get: { loadedState.memoryCloudNamespace },
                    set: { viewModel.send(.memoryCloudNamespaceChanged($0)) }
                ), prompt: Text("e.g., home, work"))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .foregroundStyle(loadedState.isMemoryCloudSyncEnabled ? .secondary : .primary)
                .disabled(loadedState.isMemoryCloudSyncEnabled)
                .accessibilityLabel(String(localized: "Memory namespace"))
                .autocorrectionDisabled()
#if os(iOS)
                .textInputAutocapitalization(.never)
#endif
            }

            if loadedState.isMemoryCloudSyncEnabled, loadedState.isMemoryCloudAvailable == nil {
                memoryCloudCheckingIndicator()
            } else {
                memoryCloudNamespaceHint(loadedState)
            }
        }
    }

    @ViewBuilder
    func memoryCloudMessages(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        if !loadedState.isLiteLLMServer {
            Text(String(localized: """
                Memory Cloud needs a LiteLLM server. Save your server settings, then enable it.
                """))
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        if let notice = loadedState.memoryCloudNotice {
            Label(notice, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if let error = loadedState.memoryCloudErrorMessage {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
        }

        if let route = loadedState.memoryCloudRequiredRoute {
            memoryCloudRouteNotice(route)
        }
    }

    func memoryCloudCheckingIndicator() -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .tint(.secondary)
                .controlSize(.small)
            Text(String(localized: "Checking memory availability..."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    func memoryCloudNamespaceHint(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Text(loadedState.isMemoryCloudSyncEnabled
            ? String(localized: "Turn sync off to change the namespace.")
            : String(localized: """
                Memories are stored under this name. Use the same one on all your devices, \
                such as your LiteLLM username.
                """))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    func memoryCloudRouteNotice(_ route: String) -> some View {
        Label(String(localized: """
            In LiteLLM, add \(route) to this key's Allowed Routes and keep the routes already listed. \
            Then try turning on sync again.
            """), systemImage: "info.circle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
    }

    func serverURLField() -> some View {
        LabeledContent("Server URL") {
            TextField(String(localized: "Server URL"), text: $serverURL)
                .labelsHidden()
                .accessibilityLabel(String(localized: "Server URL"))
                .focused($focusedField, equals: .serverURL)
                .textSelection(.enabled)
                .textContentType(.URL)
                .autocorrectionDisabled()
#if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
#endif
                .onChange(of: serverURL) { _, newValue in
                    viewModel.send(.serverURLChanged(newValue))
                }
        }
    }

    func apiKeyField() -> some View {
        LabeledContent("API Key (Optional)") {
            HStack {
                Group {
                    if isAPIKeyVisible {
                        TextField(String(localized: "API Key (Optional)"), text: $apiKey)
                            .focused($focusedField, equals: .apiKey)
                    } else {
                        SecureField(String(localized: "API Key (Optional)"), text: $apiKey)
                            .focused($focusedField, equals: .apiKey)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(String(localized: "API Key (Optional)"))
                .textSelection(.enabled)

                Button {
                    isAPIKeyVisible.toggle()
                } label: {
                    Image(systemName: isAPIKeyVisible ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
#if os(macOS)
                .buttonStyle(.borderless)
                .controlSize(.small)
#else
                .buttonStyle(.plain)
#endif
                .accessibilityLabel(
                    isAPIKeyVisible
                    ? String(localized: "Hide API Key")
                    : String(localized: "Show API Key")
                )
            }
        }
        .onChange(of: apiKey) { _, newValue in
            viewModel.send(.apiKeyChanged(newValue))
        }
    }

    func testConnectionButton(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Button {
            focusedField = nil
            viewModel.send(.testConnectionTapped)
        } label: {
            HStack(spacing: 8) {
                if loadedState.connectionStatus == .testing {
                    ProgressView()
                        .tint(.secondary)
                        .controlSize(.small)
                }
                Text(
                    loadedState.connectionStatus == .testing
                    ? String(localized: "Testing...")
                    : String(localized: "Test Connection")
                )
            }
        }
        .disabled(loadedState.serverURL.isEmpty || loadedState.connectionStatus == .testing)
#if os(macOS)
        .buttonStyle(.bordered)
#else
        .buttonStyle(.automatic)
        .tint(.primary)
#endif
    }

    func saveServerButton(_ loadedState: SettingsViewModel.LoadedState) -> some View {
        Button {
            focusedField = nil
            viewModel.send(.saveTapped)
        } label: {
            HStack {
                Text(String(localized: "Save"))
#if os(iOS)
                Spacer()
#endif
                if loadedState.isSaved {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityValue(loadedState.isSaved ? String(localized: "Saved") : "")
#if os(macOS)
        .buttonStyle(.borderedProminent)
#else
        .buttonStyle(.automatic)
        .tint(.primary)
#endif
    }

    @ViewBuilder
    func connectionStatusView(_ status: SettingsViewModel.ConnectionStatus) -> some View {
        switch status {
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
}

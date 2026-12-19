//
//  KagentSettingsSection.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The kagent section of Settings: server, sign-in provider, OAuth client, and the session.
struct KagentSettingsSection: View {
    // MARK: - Properties

    @State var viewModel = KagentSettingsViewModel()

    // MARK: - View

    var body: some View {
        KagentSettingsContent(state: viewModel.state, send: { viewModel.send($0) })
    }
}

// MARK: - KagentSettingsContent

/// Renders the kagent section from a value snapshot so previews need no live services.
struct KagentSettingsContent: View {
    // MARK: - Types

    struct State: Equatable {
        var serverURL = ""
        var issuerURL = ""
        var clientID = ""
        var isSignedIn = false
        var principalLabel = ""
        var isWorking = false
        var canCancelSignIn = false
        var errorMessage: String?
    }

    // MARK: - Properties

    let state: State
    let send: @MainActor @Sendable (KagentSettingsViewModel.Event) -> Void

    // MARK: - View

    var body: some View {
        LabeledContent(String(localized: "Server URL")) {
            KagentSettingsContent.field(
                String(localized: "Server URL"),
                prompt: String(localized: "https://kagent.example.com"),
                value: state.serverURL
            ) { send(.serverURLChanged($0)) }
        }
        .accessibilityLabel(String(localized: "kagent server URL"))

        LabeledContent(String(localized: "Sign-in Provider")) {
            KagentSettingsContent.field(
                String(localized: "Sign-in Provider"),
                prompt: String(localized: "https://id.example.com"),
                value: state.issuerURL
            ) { send(.issuerURLChanged($0)) }
        }

        LabeledContent(String(localized: "OAuth Client ID")) {
            KagentSettingsContent.field(
                String(localized: "OAuth Client ID"),
                prompt: String(localized: "Public client ID"),
                value: state.clientID
            ) { send(.clientIDChanged($0)) }
        }

        if state.isSignedIn {
            LabeledContent(String(localized: "Signed In As")) {
                Text(state.principalLabel.isEmpty ? String(localized: "Unknown user") : state.principalLabel)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
        }

        if state.isWorking {
            HStack {
                ProgressView()
                    .controlSize(.small)
                // On macOS closing the browser window reports nothing through the session, so
                // Cancel is the way back to signed-out when a sign-in is abandoned there.
                if state.canCancelSignIn {
                    actionButton(
                        role: nil,
                        title: String(localized: "Cancel"),
                        systemImage: "xmark.circle"
                    ) { send(.cancelTapped) }
                }
            }
        } else if state.isSignedIn {
            actionButton(
                role: .destructive,
                title: String(localized: "Sign Out"),
                systemImage: "rectangle.portrait.and.arrow.right"
            ) { send(.signOutTapped) }
        } else {
            actionButton(
                role: nil,
                title: String(localized: "Sign In"),
                systemImage: "person.crop.circle.badge.checkmark"
            ) { send(.signInTapped) }
        }

        if let errorMessage = state.errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }
}

// MARK: - Private

private extension KagentSettingsContent {
    static func field(
        _ label: String,
        prompt: String,
        value: String,
        onChange: @escaping @MainActor @Sendable (String) -> Void
    ) -> some View {
        TextField(label, text: Binding(get: { value }, set: onChange), prompt: Text(prompt))
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .autocorrectionDisabled()
#if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
#endif
            .accessibilityLabel(label)
    }

    func actionButton(
        role: ButtonRole?,
        title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: systemImage)
        }
#if os(macOS)
        .buttonStyle(.bordered)
#else
        .buttonStyle(.plain)
#endif
    }
}

#Preview("Signed out") {
    Form {
        Section {
            KagentSettingsContent(state: .init(
                serverURL: "https://kagent.stump.rocks",
                issuerURL: "",
                clientID: "jackfield"
            )) { _ in }
        } header: {
            Text("kagent")
        } footer: {
            Text("Sign in to browse and chat with the agents of a kagent server. Credentials stay on this device.")
        }
    }
    .formStyle(.grouped)
}

#Preview("Signed in") {
    Form {
        Section {
            KagentSettingsContent(state: .init(
                serverURL: "https://kagent.stump.rocks",
                issuerURL: "",
                clientID: "jackfield",
                isSignedIn: true,
                principalLabel: "joe",
                errorMessage: nil
            )) { _ in }
        } header: {
            Text("kagent")
        }
    }
    .formStyle(.grouped)
}

#Preview("Signing in") {
    Form {
        Section {
            KagentSettingsContent(state: .init(
                serverURL: "https://kagent.stump.rocks",
                issuerURL: "",
                clientID: "jackfield",
                isWorking: true,
                canCancelSignIn: true
            )) { _ in }
        } header: {
            Text("kagent")
        }
    }
    .formStyle(.grouped)
}

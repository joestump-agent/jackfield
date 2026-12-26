//
//  A2AServersView.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

struct A2AServersView: View {
    @State private var viewModel = A2AServersViewModel()
    @State private var secretInputs: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                TextField(String(localized: "Agent card URL or server URL"), text: Binding(
                    get: { viewModel.enteredURL },
                    set: { viewModel.send(.addURLChanged($0)) }
                ))
                Button(String(localized: "Fetch Agent Card")) {
                    viewModel.send(.fetchPreview)
                }
            } footer: {
                Text(String(localized: """
                    Add A2A agents by their server URL or card URL. Jackfield fetches the card before saving it.
                    """))
            }

            switch viewModel.state {
            case .idle, .loading:
                if case .loading = viewModel.state {
                    ProgressView()
                }
            case .failed(let message):
                Section {
                    Text(verbatim: message)
                        .foregroundStyle(.secondary)
                }
            case .preview(let draft):
                previewSection(draft)
            case .loaded(let agents):
                agentsSection(agents)
            }
        }
        .navigationTitle(String(localized: "A2A Servers"))
        .task { viewModel.send(.viewAppeared) }
    }

    @ViewBuilder
    private func previewSection(_ draft: A2AAgentDraft) -> some View {
        Section {
            Text(draft.name).font(.headline)
            if !draft.description.isEmpty {
                Text(draft.description)
            }
            HStack {
                Text(String(localized: "Endpoint"))
                Spacer()
                Text(verbatim: draft.endpointHost)
                    .foregroundStyle(.secondary)
            }
            if draft.authentication == .openIDConnect, let providerHost = draft.openIDConnectHost {
                HStack {
                    Text(String(localized: "Sign-in provider"))
                    Spacer()
                    Text(verbatim: providerHost)
                        .foregroundStyle(.secondary)
                }
            }
            if !draft.skills.isEmpty {
                skillsList(draft.skills)
            }
            declaredSignInSection(for: draft)
            signInTokenPicker(for: draft)
            if !draft.endpointHostMatchesCard {
                Text(hostMismatchNote(endpointHost: draft.endpointHost, cardHost: draft.cardHost))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !viewModel.hostMismatchAcknowledged {
                    Button(String(localized: "Send credentials to \(draft.endpointHost)")) {
                        viewModel.send(.acknowledgeHostMismatch)
                    }
                }
            }
            if !viewModel.previewSignInAgentNames.isEmpty {
                Text(viewModel.previewSignInMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button(String(localized: "Save Agent")) {
                viewModel.send(.savePreview)
            }
            .disabled(
                (!draft.endpointHostMatchesCard && !viewModel.hostMismatchAcknowledged)
                    || (draft.authentication == .none && viewModel.declaresOpenIDConnect
                        && viewModel.declaredIssuer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            )
            Button(String(localized: "Cancel"), role: .cancel) {
                viewModel.send(.clearPreview)
            }
        } header: {
            Text(String(localized: "Preview"))
        } footer: {
            Text(authenticationDescription(for: effectiveAuthentication(of: draft)))
        }
    }

    /// The token choice stays available on a host whose sign-in is already saved, where the toggle
    /// and issuer above it no longer show.
    @ViewBuilder
    private func signInTokenPicker(for draft: A2AAgentDraft) -> some View {
        if draft.hostSignIn != nil || (draft.authentication == .none && viewModel.declaresOpenIDConnect) {
            Picker(String(localized: "Token to send"), selection: Binding(
                get: { viewModel.declaredToken },
                set: { viewModel.send(.declaredTokenChanged($0)) }
            )) {
                Text(String(localized: "Access token")).tag(A2ASignInToken.accessToken)
                Text(String(localized: "ID token")).tag(A2ASignInToken.idToken)
            }
            Text(String(localized: """
                Choose the ID token only when the host asks for it, for example to check your groups. \
                It tells the host more about you.
                """))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func declaredSignInSection(for draft: A2AAgentDraft) -> some View {
        if draft.authentication == .none && draft.canDeclareSignIn {
            Toggle(String(localized: "Sign in with OpenID Connect for this host"), isOn: Binding(
                get: { viewModel.declaresOpenIDConnect },
                set: { viewModel.send(.declaresOpenIDConnectChanged($0)) }
            ))
            if viewModel.declaresOpenIDConnect {
                TextField(String(localized: "OpenID Connect issuer URL"), text: Binding(
                    get: { viewModel.declaredIssuer },
                    set: { viewModel.send(.declaredIssuerChanged($0)) }
                ))
                .autocorrectionDisabled()
                #if os(iOS)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                Text(String(localized: "Saved for agents on the same endpoint origin."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let previewError = viewModel.previewError {
                Text(verbatim: previewError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func agentsSection(_ agents: [A2AAgentCatalogEntry]) -> some View {
        Section {
            if !viewModel.signOutAgentNames.isEmpty {
                Text(String(localized: "Signed out: \(viewModel.signOutAgentNames.joined(separator: ", "))."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if agents.isEmpty {
                Text(String(localized: "No A2A agents added yet."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(agents) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.record.name)
                        if !entry.record.description.isEmpty {
                            Text(entry.record.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if viewModel.signedInAgentIDs.contains(entry.id) {
                            Text(String(localized: "Signed in"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        credentialInputs(for: entry.record)
                        if viewModel.signedInAgentIDs.contains(entry.id) {
                            Button(String(localized: "Sign Out"), role: .destructive) {
                                viewModel.send(.signOut(agentID: entry.id))
                            }
                        }
                        Button(String(localized: "Remove Agent"), role: .destructive) {
                            viewModel.send(.delete(agentID: entry.id))
                        }
                    }
                }
            }
        } header: {
            Text(String(localized: "Agents"))
        }
    }

    @ViewBuilder
    private func credentialInputs(for record: A2AAgentRecord) -> some View {
        switch record.authentication {
        case .apiKey, .bearerToken:
            SecureField(
                record.authentication == .apiKey
                    ? String(localized: "API key")
                    : String(localized: "Bearer token"),
                text: Binding(
                    get: { secretInputs[record.id] ?? "" },
                    set: { secretInputs[record.id] = $0 }
                )
            )
            Button(String(localized: "Save Credential")) {
                viewModel.send(.signIn(agentID: record.id, secret: secretInputs[record.id] ?? ""))
            }
        case .openIDConnect:
            if viewModel.offersSignIn(for: record) {
                Button(String(localized: "Sign In")) {
                    viewModel.send(.signIn(agentID: record.id, secret: ""))
                }
                .disabled(viewModel.signingInAgentIDs.contains(record.id))
            }
            if viewModel.signingInAgentIDs.contains(record.id) {
                Text(String(localized: "Signing in..."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let failure = viewModel.signInFailures[record.id] {
                Text(verbatim: failure)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .none:
            EmptyView()
        }
    }

    private func hostMismatchNote(endpointHost: String, cardHost: String) -> String {
        String(localized: "This agent sends credentials to \(endpointHost), not its card's host (\(cardHost)).")
    }

    @ViewBuilder
    private func skillsList(_ skills: [A2AAgentSkillRecord]) -> some View {
        ForEach(skills) { skill in
            VStack(alignment: .leading, spacing: 4) {
                Text(skill.name)
                if !skill.description.isEmpty {
                    Text(skill.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func effectiveAuthentication(of draft: A2AAgentDraft) -> A2AAgentAuthentication {
        draft.canDeclareSignIn && draft.authentication == .none && viewModel.declaresOpenIDConnect
            ? .openIDConnect
            : draft.authentication
    }

    private func authenticationDescription(for authentication: A2AAgentAuthentication) -> String {
        switch authentication {
        case .none:
            return String(localized: "This agent does not require sign-in.")
        case .apiKey:
            return String(localized: "This agent requires an API key stored in the Keychain.")
        case .bearerToken:
            return String(localized: "This agent requires a bearer token stored in the Keychain.")
        case .openIDConnect:
            return String(localized: "This agent requires OpenID Connect sign-in.")
        }
    }
}

#Preview {
    NavigationStack {
        A2AServersView()
    }
}

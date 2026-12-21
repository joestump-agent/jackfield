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
                Text(String(localized: "Add A2A agents by their server URL or card URL. Jackfield fetches the card before saving it."))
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
            if !draft.skills.isEmpty {
                ForEach(draft.skills) { skill in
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
            Button(String(localized: "Save Agent")) {
                viewModel.send(.savePreview)
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                viewModel.send(.clearPreview)
            }
        } header: {
            Text(String(localized: "Preview"))
        } footer: {
            Text(authenticationDescription(for: draft.authentication))
        }
    }

    @ViewBuilder
    private func agentsSection(_ agents: [A2AAgentCatalogEntry]) -> some View {
        Section {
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
                        if entry.record.authentication == .apiKey || entry.record.authentication == .bearerToken {
                            TextField(
                                entry.record.authentication == .apiKey
                                    ? String(localized: "API key")
                                    : String(localized: "Bearer token"),
                                text: Binding(
                                    get: { secretInputs[entry.id] ?? "" },
                                    set: { secretInputs[entry.id] = $0 }
                                )
                            )
                            Button(String(localized: "Save Credential")) {
                                viewModel.send(.signIn(agentID: entry.id, secret: secretInputs[entry.id] ?? ""))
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

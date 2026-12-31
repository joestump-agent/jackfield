//
//  A2AAgentDetailView.swift
//  openclient-llm
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// One saved A2A agent: its sign-in and who it is signed in as, the details saved from its card,
/// the card as the server serves it now, and Sign In, Sign Out and Remove. It reads the agent from
/// the Agents page's view model, so a change made here shows on the list too.
struct A2AAgentDetailView: View {
    // MARK: - Properties

    let agentID: String
    let viewModel: A2AServersViewModel
    @State var secretInput = ""
    @State private var isConfirmingRemoval = false
    @Environment(\.dismiss) private var dismiss

    // MARK: - View

    var body: some View {
        Group {
            if let record = viewModel.entry(agentID: agentID)?.record {
                Form {
                    summarySection(record)
                    signInSection(record)
                    connectionSection(record)
                    cardSection
                    skillsSection(record)
                    removeSection(record)
                }
                .navigationTitle(record.name)
            } else {
                ContentUnavailableView(
                    String(localized: "Agent Removed"), systemImage: "person.crop.circle.badge.xmark"
                )
            }
        }
        .task { viewModel.send(.detailAppeared(agentID: agentID)) }
        .onChange(of: viewModel.entry(agentID: agentID) == nil) { _, isGone in
            if isGone { dismiss() }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func summarySection(_ record: A2AAgentRecord) -> some View {
        Section {
            Text(record.name).font(.headline)
            if !record.description.isEmpty {
                Text(record.description)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func signInSection(_ record: A2AAgentRecord) -> some View {
        Section {
            LabeledContent(String(localized: "Status")) {
                HStack(spacing: 6) {
                    if viewModel.isEnding(record.id) { ProgressView().controlSize(.small) }
                    Text(viewModel.signInStatus(for: record))
                }
            }
            LabeledContent(String(localized: "Method"), value: Self.methodName(record.authentication))
            signInDetails(record)
            credentialInputs(for: record)
            if !viewModel.signOutAgentNames.isEmpty {
                Text(String(localized: "Signed out: \(viewModel.signOutAgentNames.joined(separator: ", "))."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if viewModel.offersSignOut(for: record) {
                Button(String(localized: "Sign Out"), role: .destructive) {
                    viewModel.send(.signOut(agentID: record.id))
                }
                .disabled(viewModel.isEnding(record.id))
            }
            if let failure = viewModel.endFailures[record.id] {
                Text(verbatim: failure).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text(String(localized: "Sign-In"))
        }
    }

    @ViewBuilder
    private func signInDetails(_ record: A2AAgentRecord) -> some View {
        if record.authentication == .openIDConnect {
            if let provider = record.cardOpenIDConnectURL.flatMap({ URL(string: $0)?.host() }) {
                LabeledContent(String(localized: "Sign-in provider"), value: provider)
            }
            LabeledContent(String(localized: "Token sent"), value: Self.tokenName(record.signInToken))
            if !record.scopes.isEmpty {
                LabeledContent(String(localized: "Scopes"), value: record.scopes.joined(separator: " "))
            }
        }
        if let headerName = record.headerName {
            LabeledContent(String(localized: "Header"), value: headerName)
        }
        if let location = record.apiKeyLocation {
            LabeledContent(String(localized: "Key location"), value: location)
        }
        if let scheme = record.securitySchemeName {
            LabeledContent(String(localized: "Security scheme"), value: scheme)
        }
    }

    @ViewBuilder
    private func removeSection(_ record: A2AAgentRecord) -> some View {
        Section {
            Button(String(localized: "Remove Agent"), role: .destructive) {
                isConfirmingRemoval = true
            }
            .disabled(viewModel.isEnding(record.id))
            .confirmationDialog(
                String(localized: "Remove \(record.name)?"),
                isPresented: $isConfirmingRemoval,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Remove Agent"), role: .destructive) {
                    viewModel.send(.delete(agentID: record.id))
                }
            } message: {
                Text(String(localized: "Its sign-in is revoked unless another saved agent shares it."))
            }
        }
    }

    // MARK: - Names

    static func methodName(_ authentication: A2AAgentAuthentication) -> String {
        switch authentication {
        case .none: String(localized: "None")
        case .apiKey: String(localized: "API key")
        case .bearerToken: String(localized: "Bearer token")
        case .openIDConnect: String(localized: "OpenID Connect")
        }
    }

    static func tokenName(_ token: A2ASignInToken) -> String {
        switch token {
        case .accessToken: String(localized: "Access token")
        case .idToken: String(localized: "ID token")
        }
    }
}

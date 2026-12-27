//
//  A2AAgentDetailView+Card.swift
//  openclient-llm
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

extension A2AAgentDetailView {
    // MARK: - Credentials

    /// Sign In for an OpenID Connect agent that needs it; a field to save or replace the key or
    /// token of an agent that is sent one.
    @ViewBuilder
    func credentialInputs(for record: A2AAgentRecord) -> some View {
        switch record.authentication {
        case .apiKey, .bearerToken:
            SecureField(
                record.authentication == .apiKey ? String(localized: "API key") : String(localized: "Bearer token"),
                text: $secretInput
            )
            Button(String(localized: "Save Credential")) {
                viewModel.send(.signIn(agentID: record.id, secret: secretInput))
                secretInput = ""
            }
        case .openIDConnect:
            if viewModel.offersSignIn(for: record) {
                Button(String(localized: "Sign In")) {
                    viewModel.send(.signIn(agentID: record.id, secret: ""))
                }
                .disabled(viewModel.signingInAgentIDs.contains(record.id))
            }
            if viewModel.signingInAgentIDs.contains(record.id) {
                Text(String(localized: "Signing in...")).font(.caption).foregroundStyle(.secondary)
            }
            if let failure = viewModel.signInFailures[record.id] {
                Text(verbatim: failure).font(.caption).foregroundStyle(.secondary)
            }
        case .none:
            EmptyView()
        }
    }

    // MARK: - Saved details

    @ViewBuilder
    func connectionSection(_ record: A2AAgentRecord) -> some View {
        Section {
            urlRow(String(localized: "Card"), record.cardURL)
            urlRow(String(localized: "Endpoint"), record.endpointURL)
            if !record.tenant.isEmpty {
                LabeledContent(String(localized: "Tenant"), value: record.tenant)
            }
            LabeledContent(
                String(localized: "Streaming"),
                value: record.supportsStreaming ? String(localized: "Yes") : String(localized: "No")
            )
            urlRow(String(localized: "Agent ID"), record.id)
        } header: {
            Text(String(localized: "Connection"))
        }
    }

    @ViewBuilder
    func skillsSection(_ record: A2AAgentRecord) -> some View {
        if !record.skills.isEmpty {
            Section {
                ForEach(record.skills) { skill in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(skill.name)
                        if !skill.description.isEmpty {
                            Text(skill.description).font(.caption).foregroundStyle(.secondary)
                        }
                        if !skill.tags.isEmpty {
                            Text(skill.tags.joined(separator: ", ")).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            } header: {
                Text(String(localized: "Skills"))
            }
        }
    }

    // MARK: - Current card

    @ViewBuilder
    var cardSection: some View {
        Section {
            switch viewModel.cards[agentID] {
            case .loaded(let card):
                cardRows(card)
            case .failed(let message):
                Text(verbatim: message).foregroundStyle(.secondary)
                Button(String(localized: "Try Again")) {
                    viewModel.send(.detailAppeared(agentID: agentID))
                }
            case .loading, nil:
                ProgressView()
            }
        } header: {
            Text(String(localized: "Agent Card"))
        }
    }

    @ViewBuilder
    private func cardRows(_ card: A2AAgentCard) -> some View {
        LabeledContent(String(localized: "Version"), value: card.version)
        ForEach(Array(card.supportedInterfaces.enumerated()), id: \.offset) { _, interface in
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(interface.protocolBinding) \(interface.protocolVersion)")
                Text(verbatim: interface.url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        LabeledContent(String(localized: "Capabilities"), value: Self.capabilities(card.capabilities))
        ForEach(card.capabilities.extensions, id: \.uri) { cardExtension in
            Text(verbatim: cardExtension.uri).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        if !card.defaultInputModes.isEmpty {
            LabeledContent(String(localized: "Input"), value: card.defaultInputModes.joined(separator: ", "))
        }
        if !card.defaultOutputModes.isEmpty {
            LabeledContent(String(localized: "Output"), value: card.defaultOutputModes.joined(separator: ", "))
        }
        if let documentation = card.documentationURL {
            Link(String(localized: "Documentation"), destination: documentation)
        }
    }

    // MARK: - Helpers

    private func urlRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(verbatim: value).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    /// The card's capabilities in a few words: what it supports, or None.
    static func capabilities(_ capabilities: A2AAgentCapabilities) -> String {
        var names: [String] = []
        if capabilities.streaming { names.append(String(localized: "Streaming")) }
        if capabilities.pushNotifications { names.append(String(localized: "Push notifications")) }
        if capabilities.extendedAgentCard { names.append(String(localized: "Extended card")) }
        if !capabilities.extensions.isEmpty {
            names.append(String(localized: "\(capabilities.extensions.count) extensions"))
        }
        return names.isEmpty ? String(localized: "None") : names.joined(separator: ", ")
    }
}

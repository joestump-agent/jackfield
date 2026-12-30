//
//  SessionInfoView.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

struct SessionInfoView: View {
    let info: SessionInfo
    let loadDetails: Bool
    @State private var viewModel: SessionInfoViewModel
    @Environment(\.dismiss) private var dismiss

    init(
        info: SessionInfo,
        loadDetails: Bool = true,
        viewModelOverride: SessionInfoViewModel? = nil
    ) {
        self.info = info
        self.loadDetails = loadDetails
        _viewModel = State(initialValue: viewModelOverride ?? SessionInfoViewModel())
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach(info.sections) { section in
                    Section(section.title) {
                        rows(section.rows)
                    }
                }
                if loadDetails {
                    stateSection(
                        title: String(localized: "Project"),
                        state: viewModel.organizationState,
                        failure: String(localized: "Project details could not be loaded."),
                        retry: { viewModel.retryOrganization() }
                    )
                    stateSection(
                        title: String(localized: "Current Agent Card"),
                        state: viewModel.cardState,
                        failure: String(localized: "Agent card could not be loaded."),
                        retry: { viewModel.retryCard() }
                    )
                }
            }
            .navigationTitle(String(localized: "Info"))
            .toolbar {
                Button(String(localized: "Done")) { dismiss() }
            }
        }
        .task(id: info.loadIdentifier) {
            if loadDetails { viewModel.load(info) }
        }
#if os(macOS)
        .formStyle(.grouped)
#endif
    }

    @ViewBuilder
    private func rows(_ rows: [SessionInfoRow]) -> some View {
        ForEach(rows) { row in
            if let url = row.url {
                LabeledContent(row.label) {
                    Link(row.value, destination: url)
                        .textSelection(.enabled)
                }
            } else {
                LabeledContent(row.label) {
                    Text(verbatim: row.value)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    @ViewBuilder
    private func stateSection(
        title: String,
        state: SessionInfoViewModel.LoadState,
        failure: String,
        retry: @escaping () -> Void
    ) -> some View {
        if state != .notNeeded {
            Section(title) {
                switch state {
                case .notNeeded:
                    EmptyView()
                case .loading:
                    ProgressView()
                        .accessibilityLabel(String(localized: "Loading details..."))
                case .failed:
                    Text(failure)
                        .foregroundStyle(.secondary)
                    Button(String(localized: "Retry")) { retry() }
                case .loaded(let section):
                    rows(section.rows)
                }
            }
        }
    }
}

#Preview {
    let record = A2AAgentRecord(
        cardURL: "https://agent.example.com/.well-known/agent-card.json",
        endpointURL: "https://agent.example.com/rpc",
        tenant: "preview",
        name: "Preview Agent",
        description: "A read-only agent card preview.",
        skills: [
            A2AAgentSkillRecord(
                id: "skill-1", name: "Research", description: "Finds information", tags: ["search"]
            )
        ],
        authentication: .none
    )
    let id = UUID(uuidString: "12345678-1234-1234-1234-123456789012") ?? UUID()
    let conversation = Conversation(
        id: id,
        title: "Preview conversation",
        modelId: Conversation.agentModelID(for: record.id),
        contextWindowTokens: 8_192,
        messages: [],
        tags: [],
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 60)
    )
    var info = SessionInfoProjection.agent(input: AgentSessionInfoInput(
        localID: id,
        conversation: conversation,
        messages: [],
        agent: A2AAgentSummary(a2a: record),
        record: record,
        contextID: "context-preview",
        taskID: "task-preview",
        currentTokenUsage: nil,
        showsTokenUsage: true
    ))
    let cardJSON = #"""
    {
      "name": "Preview Agent",
      "description": "Current card description",
      "supportedInterfaces": [{
        "url": "https://agent.example.com/rpc",
        "protocolBinding": "JSONRPC",
        "protocolVersion": "1.0"
      }],
      "version": "1.0",
      "capabilities": { "streaming": true },
      "defaultInputModes": ["text/plain"],
      "defaultOutputModes": ["text/plain"],
      "skills": [{ "id": "skill-1", "name": "Research", "description": "Finds information", "tags": ["search"] }],
      "documentationUrl": "https://agent.example.com/docs"
    }
    """#
    if let card = try? A2AAgentCard.decode(Data(cardJSON.utf8)) {
        info.sections.append(SessionInfoProjection.currentCardSection(card))
    }
    return SessionInfoView(info: info, loadDetails: false)
}

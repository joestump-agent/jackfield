//
//  A2AServersViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

@Observable
@MainActor
final class A2AServersViewModel {
    enum State: Equatable {
        case idle
        case loading
        case loaded([A2AAgentCatalogEntry])
        case preview(A2AAgentDraft)
        case failed(String)
    }

    enum Event {
        case viewAppeared
        case addURLChanged(String)
        case fetchPreview
        case savePreview
        case clearPreview
        case signIn(agentID: String, secret: String)
        case signOut(agentID: String)
        case delete(agentID: String)
        case acknowledgeHostMismatch
    }

    private(set) var state: State = .idle
    private(set) var enteredURL = ""
    /// Agents whose OpenID Connect sign-in is in flight, by agent id.
    private(set) var signingInAgentIDs: Set<String> = []
    /// Sign-in failure message per agent id, cleared when a later attempt succeeds.
    private(set) var signInFailures: [String: String] = [:]
    /// Whether the user has confirmed saving an agent whose endpoint sits on a different host
    /// than its card. Reset whenever a fresh preview is fetched.
    private(set) var hostMismatchAcknowledged = false
    private(set) var previewSignInAgentNames: [String] = []
    private(set) var signOutAgentNames: [String] = []
    private(set) var signedInAgentIDs: Set<String> = []

    var previewSignInMessage: String {
        let names = previewSignInAgentNames.joined(separator: ", ")
        return String(localized: "A valid sign-in is already shared with \(names). Saving this agent will reuse it.")
    }

    private let catalog: A2AAgentCatalog
    private let store: A2AAgentStoreProtocol

    init(
        catalog: A2AAgentCatalog = A2AAgentCatalog(),
        store: A2AAgentStoreProtocol = A2AAgentStore.shared,
        keychainManager: KeychainManagerProtocol = KeychainManager()
    ) {
        self.catalog = catalog
        self.store = store
    }

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            load()
        case .addURLChanged(let url):
            enteredURL = url
        case .fetchPreview:
            fetchPreview()
        case .savePreview:
            savePreview()
        case .clearPreview:
            load()
        case .signIn(let agentID, let secret):
            signOutAgentNames = []
            saveCredential(agentID: agentID, secret: secret)
        case .signOut(let agentID):
            let signedOutAgents = store.signOut(agentID: agentID)
            load()
            signOutAgentNames = signedOutAgents.map { $0.name }
        case .delete(let agentID):
            signOutAgentNames = []
            catalog.delete(agentID: agentID)
            load()
        case .acknowledgeHostMismatch:
            hostMismatchAcknowledged = true
        }
    }

    private func load() {
        let agents = catalog.agents()
        state = .loaded(agents)
        signedInAgentIDs = Set(agents.filter { catalog.hasValidCredential(for: $0.record) }.map { $0.id })
        previewSignInAgentNames = []
        signOutAgentNames = []
    }

    private func fetchPreview() {
        state = .loading
        hostMismatchAcknowledged = false
        previewSignInAgentNames = []
        let url = enteredURL
        Task { [weak self] in
            guard let self else { return }
            do {
                let draft = try await self.catalog.prepareAgent(urlString: url)
                self.previewSignInAgentNames = self.catalog.existingSignIn(for: draft).map { $0.name }
                self.state = .preview(draft)
            } catch let error as A2AAgentCatalogError {
                switch error {
                case .fetchFailed(let message): self.state = .failed(message)
                }
            } catch let error as A2AError {
                // An unusable address reports its own reason instead of a generic network failure.
                self.state = .failed(error.localizedDescription)
            } catch {
                self.state = .failed(A2AError.transportFailure.localizedDescription)
            }
        }
    }

    private func savePreview() {
        guard case .preview(let draft) = state else { return }
        _ = catalog.save(draft)
        load()
    }

    private func saveCredential(agentID: String, secret: String) {
        guard let agent = store.listAgents().record(named: agentID) else { return }
        switch agent.authentication {
        case .apiKey, .bearerToken:
            let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            _ = store.setCredential(for: agent, token: trimmed)
            load()
        case .openIDConnect:
            signInWithOIDC(agent: agent)
        case .none:
            break
        }
    }

    private func signInWithOIDC(agent: A2AAgentRecord) {
        signingInAgentIDs.insert(agent.id)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.store.oidcManager(for: agent).signIn()
                self.signInFailures[agent.id] = nil
                self.load()
            } catch {
                if !(error is CancellationError || (error as? URLError)?.code == .cancelled) {
                    self.signInFailures[agent.id] = error.localizedDescription
                }
            }
            self.signingInAgentIDs.remove(agent.id)
        }
    }
}

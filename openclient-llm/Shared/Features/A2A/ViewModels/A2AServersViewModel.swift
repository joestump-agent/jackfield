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

    /// The agent's card as its server serves it now, which its details page fetches.
    enum CardState: Equatable {
        case loading
        case loaded(A2AAgentCard)
        case failed(String)
    }

    enum Event {
        case viewAppeared
        case detailAppeared(agentID: String)
        case addURLChanged(String)
        case fetchPreview
        case savePreview
        case clearPreview
        case signIn(agentID: String, secret: String)
        case signOut(agentID: String)
        case delete(agentID: String)
        case acknowledgeHostMismatch
        case declaresOpenIDConnectChanged(Bool)
        case declaredIssuerChanged(String)
        case declaredTokenChanged(A2ASignInToken)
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
    /// Who each signed-in OpenID Connect agent is signed in as, when the sign-in names it.
    private(set) var principals: [String: String] = [:]
    /// The current card of each agent whose details page asked for it, by agent id.
    private(set) var cards: [String: CardState] = [:]

    /// Whether the agent's row offers Sign In: an OpenID Connect agent with no usable sign-in.
    /// A signed-in agent offers Sign Out instead.
    func offersSignIn(for record: A2AAgentRecord) -> Bool {
        record.authentication == .openIDConnect && !signedInAgentIDs.contains(record.id)
    }

    var previewSignInMessage: String {
        let names = previewSignInAgentNames.joined(separator: ", ")
        return String(localized: "A valid sign-in is already shared with \(names). Saving this agent will reuse it.")
    }

    private(set) var declaresOpenIDConnect = false
    private(set) var declaredIssuer = ""
    /// Which token a host sign-in sends to the previewed agent.
    private(set) var declaredToken: A2ASignInToken = .accessToken
    private(set) var previewError: String?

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
        case .viewAppeared, .detailAppeared:
            appeared(event)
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
        case .declaresOpenIDConnectChanged, .declaredIssuerChanged, .declaredTokenChanged:
            updateDeclaredSignIn(event)
        }
    }

    private func updateDeclaredSignIn(_ event: Event) {
        switch event {
        case .declaresOpenIDConnectChanged(let declares): declaresOpenIDConnect = declares
        case .declaredIssuerChanged(let issuer): declaredIssuer = issuer
        case .declaredTokenChanged(let token): declaredToken = token
        default: return
        }
        previewError = nil
    }

    private func load() {
        let agents = catalog.agents()
        state = .loaded(agents)
        signedInAgentIDs = Set(agents.filter { catalog.hasValidCredential(for: $0.record) }.map { $0.id })
        principals = agents.reduce(into: [:]) { result, entry in
            result[entry.id] = store.signedInPrincipal(for: entry.record)
        }
        previewSignInAgentNames = []
        signOutAgentNames = []
    }

    private func fetchPreview() {
        state = .loading
        hostMismatchAcknowledged = false
        previewSignInAgentNames = []
        declaresOpenIDConnect = false
        declaredIssuer = ""
        declaredToken = .accessToken
        previewError = nil
        let url = enteredURL
        Task { [weak self] in
            guard let self else { return }
            do {
                let draft = try await self.catalog.prepareAgent(urlString: url)
                self.previewSignInAgentNames = self.catalog.existingSignIn(for: draft).map { $0.name }
                self.declaresOpenIDConnect = draft.hostSignIn != nil
                self.declaredIssuer = draft.hostSignIn?.issuer ?? ""
                self.declaredToken = draft.signInToken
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
        guard case .preview(var draft) = state else { return }
        if draft.authentication == .none, declaresOpenIDConnect {
            do {
                draft = try draft.declaringOpenIDConnect(issuer: declaredIssuer, token: declaredToken)
            } catch let error as A2AAgentCatalogError {
                guard case .fetchFailed(let message) = error else { return }
                previewError = message
                return
            } catch {
                previewError = A2AError.invalidURL.localizedDescription
                return
            }
        }
        // A card on a host with a saved sign-in arrives with it applied, so the choice of token is
        // made on the draft itself.
        draft.hostSignIn?.token = declaredToken
        previewError = nil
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

    /// The Agents page reloads the list; an agent's details page also fetches its current card.
    private func appeared(_ event: Event) {
        guard case .detailAppeared(let agentID) = event else { return load() }
        if case .loaded = state {} else { load() }
        fetchCard(agentID: agentID)
    }

    private func fetchCard(agentID: String) {
        guard let record = entry(agentID: agentID)?.record else { return }
        cards[agentID] = .loading
        Task { [weak self] in
            guard let self else { return }
            do {
                self.cards[agentID] = .loaded(try await self.catalog.currentCard(for: record))
            } catch let error as A2AError {
                self.cards[agentID] = .failed(error.localizedDescription)
            } catch {
                self.cards[agentID] = .failed(A2AError.transportFailure.localizedDescription)
            }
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

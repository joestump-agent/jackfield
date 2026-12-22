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
        case delete(agentID: String)
    }

    private(set) var state: State = .idle
    private(set) var enteredURL = ""

    private let catalog: A2AAgentCatalog
    private let store: A2AAgentStore
    private let keychainManager: KeychainManagerProtocol

    init(
        catalog: A2AAgentCatalog = A2AAgentCatalog(),
        store: A2AAgentStore = .shared,
        keychainManager: KeychainManagerProtocol = KeychainManager()
    ) {
        self.catalog = catalog
        self.store = store
        self.keychainManager = keychainManager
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
            saveCredential(agentID: agentID, secret: secret)
        case .delete(let agentID):
            catalog.delete(agentID: agentID)
            load()
        }
    }

    private func load() {
        state = .loaded(catalog.agents())
    }

    private func fetchPreview() {
        state = .loading
        let url = enteredURL
        Task { [weak self] in
            guard let self else { return }
            do {
                let draft = try await self.catalog.prepareAgent(urlString: url)
                self.state = .preview(draft)
            } catch let error as A2AAgentCatalogError {
                switch error {
                case .fetchFailed(let message): self.state = .failed(message)
                }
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
        let origin = A2AAgentOrigin.originString(from: URL(string: agent.endpointURL) ?? URL(fileURLWithPath: "/"))
        switch agent.authentication {
        case .apiKey, .bearerToken:
            let credential = A2AAgentCredential(token: secret, origin: origin)
            _ = keychainManager.setA2AAgentCredential(credential, agentID: agent.id)
        case .none, .openIDConnect:
            break
        }
        load()
    }
}

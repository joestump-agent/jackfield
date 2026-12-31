//
//  A2AServersViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AServersViewModelTests: XCTestCase {
    // MARK: - Credentials

    func test_saveCredential_emptySecretIsNotSaved() async throws {
        // Given
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let agent = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Key agent",
            description: "",
            skills: [],
            authentication: .apiKey,
            headerName: "X-Api-Key"
        )
        await store.save(agent)
        let viewModel = makeViewModel(settings: settings, store: store, keychain: keychain)

        // When: an empty or whitespace-only secret is saved.
        viewModel.send(.signIn(agentID: agent.id, secret: ""))
        viewModel.send(.signIn(agentID: agent.id, secret: "   "))

        // Then: nothing is stored.
        XCTAssertNil(keychain.getA2AAgentCredential(agentID: agent.credentialKey ?? agent.id))

        // When: a real secret is saved.
        viewModel.send(.signIn(agentID: agent.id, secret: "key-1"))

        // Then: it is stored against the agent's endpoint origin.
        let credential = try XCTUnwrap(keychain.getA2AAgentCredential(agentID: agent.credentialKey ?? agent.id))
        XCTAssertEqual(credential.token, "key-1")
        XCTAssertEqual(credential.origin, "https://agent.example.com")
    }

    // MARK: - Preview fetching

    func test_fetchPreview_invalidURL_reportsItsOwnReason() async throws {
        // Given
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let viewModel = makeViewModel(settings: settings, store: store, keychain: keychain)

        // When: an address that is not a usable URL is fetched.
        viewModel.send(.addURLChanged(""))
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)

        // Then: the address error is reported instead of a generic network failure.
        guard case .failed(let message) = viewModel.state else {
            XCTFail("Expected a failure, got \(viewModel.state)")
            return
        }
        XCTAssertEqual(message, A2AError.invalidURL.localizedDescription)
        XCTAssertNotEqual(message, A2AError.transportFailure.localizedDescription)
    }

    func test_fetchPreview_hostMismatch_requiresAcknowledgement() async throws {
        // Given: a card served from one host whose interface lives on another.
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let card = #"""
        {
          "name": "Split host agent",
          "description": "",
          "supportedInterfaces": [{
            "url": "https://other.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "version": "1",
          "capabilities": {},
          "defaultInputModes": [],
          "defaultOutputModes": [],
          "skills": []
        }
        """#
        let viewModel = A2AServersViewModel(
            catalog: A2AAgentCatalog(settingsManager: settings, store: store, fetchCard: { _ in
                try A2AAgentCard.decode(Data(card.utf8))
            }),
            store: store,
            keychainManager: keychain
        )

        // When
        viewModel.send(.addURLChanged("https://card.example.com"))
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)

        // Then: the preview shows both hosts and the mismatch is not yet acknowledged.
        guard case .preview(let draft) = viewModel.state else {
            XCTFail("Expected a preview, got \(viewModel.state)")
            return
        }
        XCTAssertEqual(draft.endpointHost, "other.example.com")
        XCTAssertEqual(draft.cardHost, "card.example.com")
        XCTAssertFalse(draft.endpointHostMatchesCard)
        XCTAssertFalse(viewModel.hostMismatchAcknowledged)

        // When: the user acknowledges the different host.
        viewModel.send(.acknowledgeHostMismatch)

        // Then
        XCTAssertTrue(viewModel.hostMismatchAcknowledged)
    }

    func test_fetchPreview_matchingHosts_needNoAcknowledgement() async throws {
        // Given: a card whose interface lives on the same host as the card.
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let card = #"""
        {
          "name": "Same host agent",
          "description": "",
          "supportedInterfaces": [{
            "url": "https://card.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "version": "1",
          "capabilities": {},
          "defaultInputModes": [],
          "defaultOutputModes": [],
          "skills": []
        }
        """#
        let viewModel = A2AServersViewModel(
            catalog: A2AAgentCatalog(settingsManager: settings, store: store, fetchCard: { _ in
                try A2AAgentCard.decode(Data(card.utf8))
            }),
            store: store,
            keychainManager: keychain
        )

        // When
        viewModel.send(.addURLChanged("https://card.example.com"))
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)

        // Then
        guard case .preview(let draft) = viewModel.state else {
            XCTFail("Expected a preview, got \(viewModel.state)")
            return
        }
        XCTAssertTrue(draft.endpointHostMatchesCard)
    }

    func test_fetchPreview_openIDConnectAgent_namesTheSignInProviderHost() async throws {
        // Given: a card whose OpenID Connect provider sits on a host of its own.
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let card = #"""
        {
          "name": "OIDC agent",
          "description": "",
          "supportedInterfaces": [{
            "url": "https://card.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "version": "1",
          "capabilities": {},
          "defaultInputModes": [],
          "defaultOutputModes": [],
          "skills": [],
          "securitySchemes": {
            "oidc": {
              "openIdConnectSecurityScheme": {
                "openIdConnectUrl": "https://provider.example.com/.well-known/openid-configuration"
              }
            }
          },
          "security": [{"oidc": []}]
        }
        """#
        let viewModel = A2AServersViewModel(
            catalog: A2AAgentCatalog(settingsManager: settings, store: store, fetchCard: { _ in
                try A2AAgentCard.decode(Data(card.utf8))
            }),
            store: store,
            keychainManager: keychain
        )

        // When
        viewModel.send(.addURLChanged("https://card.example.com"))
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)

        // Then: the preview carries the provider's host for the sign-in provider row.
        guard case .preview(let draft) = viewModel.state else {
            XCTFail("Expected a preview, got \(viewModel.state)")
            return
        }
        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertEqual(draft.openIDConnectHost, "provider.example.com")
    }

    // MARK: - OpenID Connect sign-in

    func test_signIn_oidcAgent_runsTheFlowAndStoresCredentials() async throws {
        // Given
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(
            settingsManager: settings,
            keychainManager: keychain,
            oidcDiscovery: StubOIDCDiscoveryResolver(),
            oidcPresentationProvider: StubOIDCPresentationProvider()
        )
        let agent = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "OIDC agent",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://id.example.com/.well-known/openid-configuration"
        )
        await store.save(agent)
        let viewModel = makeViewModel(settings: settings, store: store, keychain: keychain)

        // When
        viewModel.send(.viewAppeared)
        viewModel.send(.signIn(agentID: agent.id, secret: ""))

        // Then: the flow runs to completion and the tokens are stored.
        await waitForOIDCCredentials(keychain, agentID: agent.credentialKey ?? agent.id)
        let credentials = try XCTUnwrap(keychain.getA2AAgentOIDCCredentials(agentID: agent.credentialKey ?? agent.id))
        XCTAssertEqual(credentials.accessToken, "access-1")
        XCTAssertEqual(credentials.refreshToken, "refresh-1")
        XCTAssertEqual(credentials.origin, "https://agent.example.com")
        XCTAssertTrue(viewModel.signingInAgentIDs.isEmpty)
        XCTAssertNil(viewModel.signInFailures[agent.id])
    }

    func test_savePreview_declaredHostSignIn_savesAgentAndHostSetting() async throws {
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let viewModel = makeGatewayViewModel(settings: settings, store: store, keychain: keychain)
        viewModel.send(.addURLChanged("https://gw.example.com"))
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)

        viewModel.send(.declaresOpenIDConnectChanged(true))
        viewModel.send(.declaredIssuerChanged("https://id.example.com/realms/home/"))
        viewModel.send(.savePreview)
        await waitForSave(viewModel)

        let saved = try XCTUnwrap(store.listAgents().first)
        XCTAssertEqual(saved.authentication, .openIDConnect)
        XCTAssertEqual(
            saved.cardOpenIDConnectURL,
            "https://id.example.com/realms/home/.well-known/openid-configuration"
        )
        let hostSignIn = try XCTUnwrap(settings.getA2AHostSignIns().first)
        XCTAssertEqual(hostSignIn.origin, "https://gw.example.com")
        XCTAssertEqual(hostSignIn.issuer, "https://id.example.com/realms/home")
        XCTAssertNil(viewModel.previewError)
    }

    func test_savePreview_invalidDeclaredIssuer_keepsPreviewWithoutSaving() async {
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let viewModel = makeGatewayViewModel(settings: settings, store: store, keychain: keychain)
        viewModel.send(.addURLChanged("https://gw.example.com"))
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)

        viewModel.send(.declaresOpenIDConnectChanged(true))
        viewModel.send(.declaredIssuerChanged("http://id.example.com"))
        viewModel.send(.savePreview)

        XCTAssertTrue(store.listAgents().isEmpty)
        XCTAssertTrue(settings.getA2AHostSignIns().isEmpty)
        XCTAssertNotNil(viewModel.previewError)
        guard case .preview = viewModel.state else {
            XCTFail("Expected the preview to stay, got \(viewModel.state)")
            return
        }
    }

    // MARK: - Helpers

    private func makeViewModel(
        settings: MockSettingsManager,
        store: A2AAgentStore,
        keychain: MockKeychainManager
    ) -> A2AServersViewModel {
        A2AServersViewModel(
            catalog: A2AAgentCatalog(settingsManager: settings, store: store),
            store: store,
            keychainManager: keychain
        )
    }

    private func makeGatewayViewModel(
        settings: MockSettingsManager,
        store: A2AAgentStore,
        keychain: MockKeychainManager
    ) -> A2AServersViewModel {
        let card = gatewayCard
        return A2AServersViewModel(
            catalog: A2AAgentCatalog(
                settingsManager: settings,
                store: store,
                fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
            ),
            store: store,
            keychainManager: keychain
        )
    }

    private var gatewayCard: String {
        #"""
        {
          "name": "Gateway agent",
          "description": "",
          "supportedInterfaces": [{
            "url": "https://gw.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "version": "1",
          "capabilities": {"streaming": true},
          "skills": []
        }
        """#
    }

    /// Yields until the view model leaves `.loading`, so a fetch kicked off in a task has landed.
    private func waitForStateToSettle(_ viewModel: A2AServersViewModel) async {
        var attempts = 0
        while case .loading = viewModel.state, attempts < 200 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
    }

    /// Yields until the previewed agent is saved.
    private func waitForSave(_ viewModel: A2AServersViewModel) async {
        var attempts = 0
        while viewModel.isSavingPreview, attempts < 200 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
    }

    /// Yields until the Keychain holds the agent's OpenID Connect credentials.
    private func waitForOIDCCredentials(_ keychain: MockKeychainManager, agentID: String) async {
        var attempts = 0
        while keychain.getA2AAgentOIDCCredentials(agentID: agentID) == nil, attempts < 200 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
    }
}

// MARK: - Token choice

extension A2AServersViewModelTests {
    func test_savePreview_declaredHostSignIn_savesTheChosenToken() async throws {
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let viewModel = makeGatewayViewModel(settings: settings, store: store, keychain: keychain)
        viewModel.send(.addURLChanged("https://gw.example.com"))
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)
        XCTAssertEqual(viewModel.declaredToken, .accessToken)

        viewModel.send(.declaresOpenIDConnectChanged(true))
        viewModel.send(.declaredIssuerChanged("https://id.example.com"))
        viewModel.send(.declaredTokenChanged(.idToken))
        viewModel.send(.savePreview)
        await waitForSave(viewModel)

        XCTAssertEqual(store.listAgents().first?.signInToken, .idToken)
        XCTAssertEqual(settings.getA2AHostSignIns().first?.token, .idToken)
    }

    func test_savePreview_hostWithASavedSignIn_canStillChangeTheToken() async throws {
        // Given: the host was set up before the token could be chosen.
        let settings = MockSettingsManager()
        settings.setA2AHostSignIns([
            A2AHostSignIn(origin: "https://gw.example.com", issuer: "https://id.example.com")
        ])
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(settingsManager: settings, keychainManager: keychain)
        let viewModel = makeGatewayViewModel(settings: settings, store: store, keychain: keychain)
        viewModel.send(.addURLChanged("https://gw.example.com"))
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)

        // When
        viewModel.send(.declaredTokenChanged(.idToken))
        viewModel.send(.savePreview)
        await waitForSave(viewModel)

        // Then: this agent and the next one on the host are sent the ID token.
        XCTAssertEqual(store.listAgents().first?.signInToken, .idToken)
        XCTAssertEqual(settings.getA2AHostSignIns().first?.token, .idToken)
        viewModel.send(.fetchPreview)
        await waitForStateToSettle(viewModel)
        XCTAssertEqual(viewModel.declaredToken, .idToken)
    }
}

// MARK: - Sign In row

extension A2AServersViewModelTests {
    func test_offersSignIn_oidcAgent_onlyUntilItIsSignedIn() async throws {
        // Given
        let settings = MockSettingsManager()
        let keychain = MockKeychainManager()
        let store = A2AAgentStore(
            settingsManager: settings,
            keychainManager: keychain,
            oidcDiscovery: StubOIDCDiscoveryResolver(),
            oidcPresentationProvider: StubOIDCPresentationProvider()
        )
        let agent = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "OIDC agent",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: "https://id.example.com/.well-known/openid-configuration"
        )
        await store.save(agent)
        let viewModel = A2AServersViewModel(
            catalog: A2AAgentCatalog(settingsManager: settings, store: store),
            store: store,
            keychainManager: keychain
        )
        viewModel.send(.viewAppeared)
        XCTAssertTrue(viewModel.offersSignIn(for: agent))

        // When
        viewModel.send(.signIn(agentID: agent.id, secret: ""))
        var attempts = 0
        while !viewModel.signedInAgentIDs.contains(agent.id), attempts < 200 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }

        // Then: a signed-in agent offers Sign Out, not Sign In as well.
        XCTAssertTrue(viewModel.signedInAgentIDs.contains(agent.id))
        XCTAssertFalse(viewModel.offersSignIn(for: agent))
    }
}

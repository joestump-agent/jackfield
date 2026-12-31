//
//  ChatTargetPickerSignInTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Observation
import XCTest
@testable import openclient_llm

/// The picker's single checkmark, the Sign In it offers only to agents that need it, and an agent
/// chat whose Send follows the typed draft once its agent is signed in.
@MainActor
final class ChatTargetPickerSignInTests: XCTestCase {
    // MARK: - Properties

    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!
    private var store: A2AAgentStore!

    /// An agent signed in through its host and sent the ID token, as a gateway that checks groups
    /// asks for.
    private let idTokenAgent = A2AAgentRecord(
        id: "stumpy",
        cardURL: "https://agent.example.com/.well-known/agent-card.json",
        endpointURL: "https://agent.example.com/rpc",
        tenant: "",
        name: "stumpy",
        description: "",
        skills: [],
        authentication: .openIDConnect,
        cardOpenIDConnectURL: "https://id.example.com/.well-known/openid-configuration",
        signInToken: .idToken
    )
    private let anonymousAgent = A2AAgentRecord(
        id: "coder",
        cardURL: "https://coder.example.com/.well-known/agent-card.json",
        endpointURL: "https://coder.example.com/rpc",
        tenant: "",
        name: "coder",
        description: "",
        skills: [],
        authentication: .none
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        store = A2AAgentStore(
            settingsManager: settings,
            keychainManager: keychain,
            oidcDiscovery: StubOIDCDiscoveryResolver(),
            oidcPresentationProvider: StubOIDCPresentationProvider()
        )
        StubOIDCPresentationProvider.idToken = makeIDToken(expiresIn: 3600)
    }

    override func tearDown() async throws {
        StubOIDCPresentationProvider.idToken = nil
        store = nil
        keychain = nil
        settings = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Single checkmark

    func test_isSelected_agentTarget_marksTheAgentAndNoModel() {
        // Given: the chat moved to an agent, while the chat server's saved model stays set.
        let target = ChatTarget.agent(A2AAgentSummary(a2a: idTokenAgent))

        // Then: the one checkmark is the agent's.
        XCTAssertTrue(target.isSelected(.a2a(idTokenAgent)))
        XCTAssertFalse(target.isSelected(.a2a(anonymousAgent)))
        XCTAssertFalse(target.isSelected(LLMModel(id: "gpt-4")))
    }

    func test_isSelected_modelTarget_marksTheModelAndNoAgent() {
        // Given
        let target = ChatTarget.model(LLMModel(id: "gpt-4"))

        // Then
        XCTAssertTrue(target.isSelected(LLMModel(id: "gpt-4")))
        XCTAssertFalse(target.isSelected(LLMModel(id: "llama3")))
        XCTAssertFalse(target.isSelected(.a2a(idTokenAgent)))
    }

    // MARK: - Tests — Sign In in the picker

    func test_needsSignIn_idTokenAgent_isOfferedUntilTheSignInLands() async {
        // Given: the records as the store keeps them, under their derived ids.
        let oidcAgent = await store.save(idTokenAgent)
        let openAgent = await store.save(anonymousAgent)
        let sut = ChatTargetAgentsModel(a2aAgentStore: store)
        sut.load()

        // Then: only the OpenID Connect agent that is not signed in is offered Sign In.
        XCTAssertTrue(sut.needsSignIn(.a2a(oidcAgent)))
        XCTAssertFalse(sut.needsSignIn(.a2a(openAgent)))

        // When
        sut.signInTapped(for: .a2a(oidcAgent))
        await waitUntil { !sut.needsSignIn(.a2a(oidcAgent)) }

        // Then: the signed-in agent is offered no Sign In, here or after a reload.
        XCTAssertFalse(sut.needsSignIn(.a2a(oidcAgent)))
        sut.load()
        XCTAssertFalse(sut.needsSignIn(.a2a(oidcAgent)))
    }

    // MARK: - Tests — Send after sign-in

    func test_isSignedIn_idTokenAgent_readsTheCredentialTheSignInStored() async throws {
        // Given
        await store.save(idTokenAgent)
        XCTAssertFalse(store.isSignedIn(idTokenAgent))

        // When
        try await store.oidcManager(for: idTokenAgent).signIn()

        // Then: the send path's lookup finds the ID token under the agent's credential key.
        XCTAssertTrue(store.isSignedIn(idTokenAgent))
        XCTAssertTrue(store.isSignedIn(anonymousAgent))
    }

    func test_draftChanged_isObserved_soSendFollowsTheTypedText() async throws {
        // Given: a signed-in agent's chat.
        await store.save(idTokenAgent)
        try await store.oidcManager(for: idTokenAgent).signIn()
        let agent = idTokenAgent
        let signInStore = try XCTUnwrap(store)
        let sut = A2ATurnEngine(
            agent: A2AAgentSummary(a2a: agent),
            a2aRepository: ScriptedA2ARepository(),
            conversationRepository: MockConversationRepository(),
            isSignedIn: { signInStore.isSignedIn(agent) }
        )
        let changed = expectation(description: "the draft change is observed")
        withObservationTracking {
            _ = sut.draft
            _ = sut.canSend
        } onChange: {
            changed.fulfill()
        }

        // When
        sut.send(.draftChanged("Is the fleet healthy?"))

        // Then: the view that reads the draft hears of it, and Send is enabled.
        await fulfillment(of: [changed], timeout: 1)
        XCTAssertFalse(sut.isSignedOut)
        XCTAssertTrue(sut.canSend)
    }

    func test_composerNotice_signedOutAgent_saysSoAndNamesTheAgent() async throws {
        // Given: an agent whose sign-in is missing.
        await store.save(idTokenAgent)
        let agent = idTokenAgent
        let signInStore = try XCTUnwrap(store)
        let summary = A2AAgentSummary(a2a: agent)
        let engine = A2ATurnEngine(
            agent: summary,
            a2aRepository: ScriptedA2ARepository(),
            conversationRepository: MockConversationRepository(),
            isSignedIn: { signInStore.isSignedIn(agent) }
        )
        let sut = AgentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: summary)

        // When
        sut.setComposerText("Hello")

        // Then: the composer says why instead of a silently grey Send.
        XCTAssertTrue(engine.isSignedOut)
        XCTAssertFalse(sut.canSend)
        XCTAssertEqual(sut.composerNotice?.text, String(
            localized: "Sign in to \(summary.name) to chat with it: choose Sign In under Agents in the chat's picker."
        ))
    }

    // MARK: - Helpers

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        var attempts = 0
        while !condition(), attempts < 200 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
    }

    private func makeIDToken(expiresIn: TimeInterval) -> String {
        let now = Date().timeIntervalSince1970
        let claims: [String: Any] = [
            "iss": "https://id.example.com", "sub": "person-1", "aud": "jackfield",
            "iat": Int(now), "exp": Int(now + expiresIn), "groups": ["family"]
        ]
        return [["alg": "none"], claims].map { part in
            let data = (try? JSONSerialization.data(withJSONObject: part)) ?? Data()
            return data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }.joined(separator: ".") + ".signature"
    }
}

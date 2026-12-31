//
//  A2AAgentStore+Snapshot.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AAgentSnapshot

/// The saved agents and their sign-in state as the store last read them. Views read only this, so
/// rendering makes no Keychain read and decodes no agent list, and every view that shows an agent
/// or its sign-in follows a change by itself.
@Observable
@MainActor
final class A2AAgentSnapshot {
    /// The sign-in an agent uses: the credential it shares and the token of it that it is sent.
    nonisolated struct SignInKey: Hashable, Sendable {
        let credentialKey: String
        let token: A2ASignInToken

        init?(_ agent: A2AAgentRecord) {
            guard let credentialKey = agent.credentialKey else { return nil }
            self.credentialKey = credentialKey
            token = agent.signInToken
        }
    }

    nonisolated enum SignIn: Equatable, Sendable {
        case usable
        case missing
        /// The Keychain could not be read, which says nothing about whether the sign-in is there.
        case unreadable
    }

    fileprivate(set) var agents: [A2AAgentRecord] = []
    fileprivate(set) var signIns: [SignInKey: SignIn] = [:]
    @ObservationIgnored fileprivate(set) var isLoaded = false
}

// MARK: - Reads and refresh

extension A2AAgentStore {
    /// The saved agents, from memory. The first read loads them, for a caller that runs before the
    /// app's launch has.
    func listAgents() -> [A2AAgentRecord] {
        if !snapshot.isLoaded { refreshAgents() }
        return snapshot.agents
    }

    /// Whether a chat with the agent can send, from memory. Sending reads the credential itself, so
    /// a sign-in the Keychain could not be read for is not called missing here.
    func isSignedIn(_ agent: A2AAgentRecord) -> Bool {
        guard agent.authentication != .none else { return true }
        guard let key = A2AAgentSnapshot.SignInKey(agent) else { return false }
        if !snapshot.isLoaded { refreshAgents() }
        return (snapshot.signIns[key] ?? .missing) != .missing
    }

    /// Reads the stored agents, finishing the migrations and cleanups that wait, and refreshes the
    /// snapshot from them. It runs at launch, on every return to the foreground, after a data reset
    /// and before every change to the agents, never while a view renders.
    @discardableResult
    func refreshAgents() -> [A2AAgentRecord] {
        let agents = reconcileStoredAgents()
        publishSnapshot()
        snapshot.isLoaded = true
        return agents
    }

    /// Refreshes the snapshot from what is stored now and writes nothing, so it is safe in the
    /// middle of a sign-in or a refresh that still has to verify what it stored. Values that did
    /// not change are not set again, so no view is told of them.
    func publishSnapshot() {
        let agents = settingsManager.getA2AAgents()
        var signIns: [A2AAgentSnapshot.SignInKey: A2AAgentSnapshot.SignIn] = [:]
        for agent in agents {
            guard let key = A2AAgentSnapshot.SignInKey(agent), signIns[key] == nil else { continue }
            signIns[key] = readSignIn(for: agent)
        }
        if snapshot.agents != agents { snapshot.agents = agents }
        if snapshot.signIns != signIns { snapshot.signIns = signIns }
    }

    private func readSignIn(for agent: A2AAgentRecord) -> A2AAgentSnapshot.SignIn {
        guard let identity = agent.credentialIdentity else { return .missing }
        switch agent.authentication {
        case .none:
            return .usable
        case .apiKey, .bearerToken:
            let stored = credentialStorage.peekStaticCredential(identity: identity)
            if stored.credential != nil { return .usable }
            return stored.readFailed ? .unreadable : .missing
        case .openIDConnect:
            let stored = credentialStorage.peekOIDCCredentials(identity: identity)
            guard let credentials = stored.credentials else { return stored.readFailed ? .unreadable : .missing }
            return Self.credentials(credentials, serve: agent) ? .usable : .missing
        }
    }

    /// Whether a stored sign-in holds the token the agent is sent.
    static func credentials(_ credentials: A2AAgentOIDCCredentials, serve agent: A2AAgentRecord) -> Bool {
        guard agent.signInToken == .idToken else { return true }
        guard let idToken = credentials.idToken, !idToken.isEmpty else { return false }
        return credentials.idTokenExpirationDate != nil
    }
}

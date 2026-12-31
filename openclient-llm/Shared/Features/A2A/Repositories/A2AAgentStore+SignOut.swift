//
//  A2AAgentStore+SignOut.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Sign out and removal

extension A2AAgentStore {
    @discardableResult
    func delete(agentID: String) async -> Bool {
        await afterEarlierChanges { await self.deleteNow(agentID: agentID) }
    }

    private func deleteNow(agentID: String) async -> Bool {
        let agents = refreshAgents()
        defer { publishSnapshot() }
        guard let agent = agents.record(named: agentID) else { return true }
        let affected = agent.credentialIdentity.map { identity in
            agents.filter { $0.credentialIdentity == identity }
        } ?? [agent]
        let cleanup = removalCleanup(agent, remaining: agents.filter { $0.id != agent.id }, affected: affected)
        // The record is only removed once its sign-in is gone, so a cleanup or revocation that did
        // not complete leaves the record and its retry ids for another attempt.
        let isSignInGone = await end(cleanup, of: affected)
        let current = settingsManager.getA2AAgents()
        let remaining = current.filter { $0.id != agent.id }
        guard isSignInGone, persistAgents(remaining, previous: current) else {
            credentialStorage.migrate(agents: current)
            reconcileOIDCManagers(agents: current)
            return false
        }
        credentialStorage.migrate(agents: remaining)
        reconcileOIDCManagers(agents: remaining)
        // What hears of the deletion reads the agents left.
        publishSnapshot()
        NotificationCenter.default.post(name: .a2aAgentDidDelete, object: agentID)
        return true
    }

    @discardableResult
    func signOut(agentID: String) async -> [A2AAgentRecord] {
        await afterEarlierChanges { await self.signOutNow(agentID: agentID) }
    }

    private func signOutNow(agentID: String) async -> [A2AAgentRecord] {
        let agents = refreshAgents()
        defer { publishSnapshot() }
        guard let agent = agents.record(named: agentID) else { return [] }
        let affected: [A2AAgentRecord]
        let cleanup: A2ACredentialCleanup?
        if let identity = agent.credentialIdentity {
            affected = agents.filter { $0.credentialIdentity == identity }
            cleanup = sharedSignInCleanup(identity: identity, legacyAgents: affected)
        } else {
            affected = [agent]
            cleanup = legacySignInCleanup(agent: agent)
        }
        guard await end(cleanup, of: affected) else {
            reconcileOIDCManagers(agents: settingsManager.getA2AAgents())
            return []
        }
        let signedOutIDs = Set(affected.map(\.id))
        reconcileOIDCManagers(agents: settingsManager.getA2AAgents().filter { !signedOutIDs.contains($0.id) })
        return affected
    }

    /// Runs a change once the ones before it are done, because each reads what the last one left. The change outlives
    /// the view that asked for it.
    func afterEarlierChanges<Value: Sendable>(
        _ change: @escaping @MainActor () async -> Value
    ) async -> Value {
        let earlier = changeUnderWay
        let task = Task {
            await earlier?.value
            return await change()
        }
        changeUnderWay = Task { _ = await task.value }
        return await task.value
    }

    /// Revokes the tokens of a cleanup and deletes its entries, while the agents that send those tokens send nothing.
    func end(_ cleanup: A2ACredentialCleanup?, of agents: [A2AAgentRecord]) async -> Bool {
        guard let cleanup else { return false }
        guard cleanup.needsRevocation else { return finish(cleanup) }
        let keys = Set(agents.compactMap(\.credentialKey)).intersection(cleanup.ids)
        endingCredentialKeys.formUnion(keys)
        defer { endingCredentialKeys.subtract(keys) }
        for agent in agents where agent.credentialKey.map(keys.contains) == true {
            dropOIDCManagers(agentID: agent.id)
        }
        guard let revoked = await revokingTokens(of: cleanup) else { return false }
        return finish(revoked)
    }

    /// Asks the server to revoke a sign-in's token, for as long as `revocationTimeout`.
    /// - returns: Whether the server confirmed it, or has no way to.
    internal func revoke(_ credentials: A2AAgentOIDCCredentials?, metadata: A2AAgentOAuthMetadata?) async -> Bool {
        guard let revocationEndpoint = metadata?.revocationEndpoint.flatMap(URL.init(string:)) else {
            // OIDC discovery does not require a revocation endpoint. There is no server-side
            // revocation to wait for in that case.
            return true
        }
        let refreshToken = credentials?.refreshToken
        let accessToken = credentials?.accessToken
        guard let token = refreshToken?.isEmpty == false ? refreshToken : accessToken,
              !token.isEmpty else { return true }

        let session = revokeSession
        let timeout = revocationTimeout
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                if let refreshToken, !refreshToken.isEmpty {
                    return await AppAuthOIDCManager.revokeChecked(
                        endpoint: revocationEndpoint,
                        clientID: A2AAgentOIDCAuthManager.clientID,
                        token: refreshToken,
                        session: session
                    )
                }
                return await AppAuthOIDCManager.revokeAccessTokenChecked(
                    endpoint: revocationEndpoint,
                    clientID: A2AAgentOIDCAuthManager.clientID,
                    accessToken: accessToken ?? "",
                    session: session
                )
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            // The first answer counts. Cancelling the group closes a request that never got one.
            let isRevoked = await group.next() ?? false
            group.cancelAll()
            return isRevoked
        }
    }
}

//
//  KagentRepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

// MARK: - KagentTurnStream

/// One A2A turn in progress.
///
/// `responses` is the raw `StreamResponse` sequence of
/// `lf.a2a.v1.A2AService/SendStreamingMessage`. It is deliberately not mapped to a feature
/// event yet: the streamed-turn mapping belongs to agent chat (#86), which replaces this shape.
/// A stream that fails to start, including a signed-out refusal, ends the sequence with
/// `.complete(code:error:trailers:)`.
nonisolated struct KagentTurnStream: Sendable {
    let responses: AsyncStream<StreamResult<Lf_A2a_V1_StreamResponse>>

    private let cancelStream: @Sendable () -> Void

    init(
        responses: AsyncStream<StreamResult<Lf_A2a_V1_StreamResponse>>,
        cancel: @escaping @Sendable () -> Void
    ) {
        self.responses = responses
        cancelStream = cancel
    }

    /// Closes the client stream. It does not cancel the agent's run on the server: A2A has a
    /// cancel call of its own, which agent chat owns.
    func cancel() {
        cancelStream()
    }
}

// MARK: - KagentRepository

/// kagent data access for UseCases and ViewModels.
///
/// Sessions are remote-first: nothing returned here is written to the local `Conversation`
/// store, drafts, backups, or sync.
nonisolated protocol KagentRepository: Sendable {
    /// The signed-in user. Throws when the token was refused.
    func currentUser() async throws -> KagentUser

    /// Every agent in a namespace, or in every namespace the signed-in user can reach.
    func listAgents(namespace: String?) async throws -> [KagentAgentSummary]

    /// One agent by its `namespace/name` identifier.
    func getAgent(id: String) async throws -> KagentAgentDetail

    /// Every session of the signed-in user, narrowed to one agent by its `namespace/name`.
    func listSessions(agentID: String?) async throws -> [KagentSessionSummary]

    func getSession(id: String) async throws -> KagentSessionSummary

    /// Creates a session with an agent. An empty `name` leaves it untitled.
    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary

    /// Sends one user message to a session and streams the agent's answer.
    func streamTurn(sessionID: String, agentID: String, text: String) async throws -> KagentTurnStream
}

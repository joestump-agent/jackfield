//
//  UnconfiguredKagentRepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The repository of a kagent configuration no request can be built from. Every call fails
/// with the configuration problem, which is what the screen that asked shows.
nonisolated struct UnconfiguredKagentRepository: KagentRepository {
    let error: any Error

    func currentUser() async throws -> KagentUser { throw error }

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] { throw error }

    func getAgent(id: String) async throws -> KagentAgentDetail { throw error }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] { throw error }

    func getSession(id: String) async throws -> KagentSessionSummary { throw error }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary { throw error }

    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> KagentTurnStream { throw error }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        throw error
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState { throw error }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript { throw error }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? { throw error }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] { throw error }
}

extension ConnectKagentRepository {
    /// The repository for the configured server, or one that fails every call with the reason
    /// it could not be built, such as a missing or malformed server URL.
    @MainActor static func liveOrUnconfigured() -> any KagentRepository {
        do {
            return try live()
        } catch {
            return UnconfiguredKagentRepository(error: error)
        }
    }
}

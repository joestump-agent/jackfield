//
//  KagentRepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentRepository

/// Test-only seam left over from the removed kagent API.
///
/// The live kagent API is gone; real agent traffic goes through `A2ARepository`. Only the scripted
/// test doubles and the launch fallback conform to this protocol, and it is scheduled to go when the
/// engine test suites move to the A2A repository double.
nonisolated protocol KagentRepository: Sendable {
    func streamTurn(sessionID: String, agentID: String, text: String, messageID: String) async throws -> AgentTurnStream
    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> AgentTurnStream
    @discardableResult
    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> AgentTurnState
    func loadTranscript(sessionID: String, agentID: String) async throws -> AgentTranscript
    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date?
    func activeSessions(agentID: String) async throws -> [A2AActiveContext]
    func createSession(agentID: String, name: String) async throws -> A2AContextSummary
    func listSessions(agentID: String?) async throws -> [A2AContextSummary]
    func getSession(id: String) async throws -> A2AContextSummary
    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> AgentTurnStream
}

// MARK: - UnavailableKagentRepository

/// The default repository, used when no live one is configured: a chat with no agent card behind
/// it, and the launch reconciliation of the open chats. Its reads answer empty, so an empty
/// transcript and a silent no-op reconciliation are what a device without a repository sees, and
/// its operations throw, which is the honest answer when nothing stands behind them.
nonisolated struct UnavailableKagentRepository: KagentRepository {
    func streamTurn(sessionID: String, agentID: String, text: String, messageID: String) async throws -> AgentTurnStream {
        throw AgentChatError.unavailable
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> AgentTurnStream {
        throw AgentChatError.unavailable
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> AgentTurnState {
        throw AgentChatError.unavailable
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> AgentTranscript {
        throw AgentChatError.unavailable
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? {
        throw AgentChatError.unavailable
    }

    func activeSessions(agentID: String) async throws -> [A2AActiveContext] {
        []
    }

    func createSession(agentID: String, name: String) async throws -> A2AContextSummary {
        throw AgentChatError.unavailable
    }

    func listSessions(agentID: String?) async throws -> [A2AContextSummary] {
        []
    }

    func getSession(id: String) async throws -> A2AContextSummary {
        throw AgentChatError.unavailable
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> AgentTurnStream {
        throw AgentChatError.unavailable
    }
}

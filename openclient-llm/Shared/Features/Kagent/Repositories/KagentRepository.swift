//
//  KagentRepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentTurnStream

/// One A2A turn in progress, adapted to the existing agent-chat view model event shape.
nonisolated struct KagentTurnStream: Sendable {
    let events: AsyncStream<KagentTurnEvent>

    private let cancelStream: @Sendable () -> Void
    private let producingTask: Task<Void, Never>

    init(
        cancel: @escaping @Sendable () -> Void = {},
        produce: @escaping @Sendable (AsyncStream<KagentTurnEvent>.Continuation) async -> Void
    ) {
        cancelStream = cancel
        let (stream, continuation) = AsyncStream<KagentTurnEvent>.makeStream()
        events = stream
        producingTask = Task {
            await produce(continuation)
            continuation.finish()
        }
        continuation.onTermination = { [producingTask] _ in producingTask.cancel() }
    }

    func cancel() {
        cancelStream()
        producingTask.cancel()
    }
}

// MARK: - KagentRepository

/// Compatibility seam for agent-chat code that has not been renamed yet.
///
/// The live kagent API was removed; real agent traffic goes through `A2ARepository`. This protocol
/// remains only as a narrow fallback seam for old tests and for code that issue #192 will rename.
nonisolated protocol KagentRepository: Sendable {
    func streamTurn(sessionID: String, agentID: String, text: String, messageID: String) async throws -> KagentTurnStream
    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream
    @discardableResult
    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState
    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript
    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date?
    func activeSessions(agentID: String) async throws -> [KagentActiveSession]
    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary
    func listSessions(agentID: String?) async throws -> [KagentSessionSummary]
    func getSession(id: String) async throws -> KagentSessionSummary
    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream
}

// MARK: - UnavailableKagentRepository

/// The default repository, used when no live one is configured: a chat with no agent card behind
/// it, and the launch reconciliation of the open chats. Its reads answer empty, so an empty
/// transcript and a silent no-op reconciliation are what a device without a repository sees, and
/// its operations throw, which is the honest answer when nothing stands behind them.
nonisolated struct UnavailableKagentRepository: KagentRepository {
    func streamTurn(sessionID: String, agentID: String, text: String, messageID: String) async throws -> KagentTurnStream {
        throw KagentError.unavailable
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        throw KagentError.unavailable
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        throw KagentError.unavailable
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        throw KagentError.unavailable
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? {
        throw KagentError.unavailable
    }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] {
        []
    }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        throw KagentError.unavailable
    }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] {
        []
    }

    func getSession(id: String) async throws -> KagentSessionSummary {
        throw KagentError.unavailable
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        throw KagentError.unavailable
    }
}

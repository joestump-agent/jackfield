//
//  ScriptedA2ARepository+Endpoints.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// The two protocols' calls, answered from the scripts a test wrote: the engine's `A2ARepository`
/// surface and the owner's `KagentRepository` surface.
extension ScriptedA2ARepository {
    // MARK: - A2ARepository

    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult {
        record("sendMessage")
        return .message(
            A2AMessage(
                messageID: UUID().uuidString, contextID: request.message.contextID,
                taskID: request.message.taskID, role: .agent, parts: request.message.parts,
                metadata: [:], extensions: [], referenceTaskIDs: []
            )
        )
    }

    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        try await startTurn(request)
    }

    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        let script = lock.withLock {
            calls.append("startTurn")
            streamedTurns.append(
                SentTurn(
                    contextID: request.message.contextID, agentID: "", text: request.message.text,
                    messageID: request.message.messageID, metadata: request.message.metadata
                )
            )
            if turnScripts.count > 1 { return turnScripts.removeFirst() }
            return turnScripts.first ?? nextTurn
        }
        return a2aStream(for: script)
    }

    func subscribeToTask(id: String) async throws -> A2ATurnStream {
        let script = lock.withLock {
            calls.append("subscribeToTask")
            subscribedTaskIDs.append(id)
            return subscriptions.count > 1 ? subscriptions.removeFirst() : subscriptions.first ?? TurnScript()
        }
        return a2aStream(for: script)
    }

    func getTask(id: String, historyLength: Int?) async throws -> A2ATask {
        record("getTask")
        return A2ATask(
            id: id, contextID: "", status: A2ATaskStatus(state: .completed, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
    }

    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        if query.statusTimestampAfter == nil {
            let script = lock.withLock {
                calls.append("listTasks")
                return (error: transcriptError, tasks: query.contextID.isEmpty
                    ? listedTasks : taskTranscripts[query.contextID] ?? [])
            }
            if let error = script.error { throw error }
            return script.tasks
        }
        let answer = lock.withLock {
            calls.append("latestTaskStatus")
            activityChecks.append(query.statusTimestampAfter ?? .distantPast)
            return activityAnswers.count > 1 ? activityAnswers.removeFirst() : activityAnswers.first
        }
        if let error = answer?.error { throw error }
        guard let newest = answer?.newest else { return [] }
        return [
            A2ATask(
                id: "activity-probe", contextID: query.contextID,
                status: A2ATaskStatus(state: .working, message: nil, timestamp: newest),
                artifacts: [], history: [], metadata: [:]
            )
        ]
    }

    @discardableResult
    func cancelTask(id: String) async throws -> A2ATask {
        let script = lock.withLock {
            calls.append("cancelTask")
            cancelledRuns.append(CancelledRun(sessionID: "", agentID: "", taskID: id))
            let held = cancelGate
            cancelGate = nil
            takenCancelRelease = held?.release
            return (error: cancelError, state: cancelState, gate: held?.stream)
        }
        if let gate = script.gate {
            for await _ in gate {}
        }
        if let error = script.error { throw error }
        return A2ATask(
            id: id, contextID: "", status: A2ATaskStatus(state: script.state, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
    }

    // MARK: - KagentRepository

    func currentUser() async throws -> A2AUser {
        record("currentUser")
        return A2AUser(id: "user-1", label: "joe")
    }

    func listAgents(namespace: String?) async throws -> [A2AAgentSummary] {
        lock.withLock { calls.append("listAgents") }
        return lock.withLock { listedAgents }
    }

    func getAgent(id: String) async throws -> A2AAgentDetail {
        throw AgentChatError.notFound
    }

    func listSessions(agentID: String?) async throws -> [A2AContextSummary] {
        let script = lock.withLock {
            calls.append("listSessions")
            listedAgentIDs.append(agentID)
            let gate = listSessionsGate
            listSessionsGate = nil
            heldListSessionsGate = gate
            return (error: listSessionsError, sessions: sessions, gate: gate)
        }
        if let gate = script.gate {
            // The wait ends when the caller is cancelled or the test releases the gate.
            await withTaskCancellationHandler {
                await gate.wait()
            } onCancel: {
                Task { await gate.release() }
            }
            if Task.isCancelled {
                lock.withLock { cancelledListSessions += 1 }
                throw AgentChatError.cancelled
            }
        }
        if let error = script.error { throw error }
        return script.sessions
    }

    func getSession(id: String) async throws -> A2AContextSummary {
        throw lock.withLock { getSessionError ?? .notFound }
    }

    func deleteSession(id: String) async throws {
        record("deleteSession")
        lock.withLock { deletedSessionIDs.append(id) }
        if let error = lock.withLock({ deleteError }) { throw error }
    }

    func createSession(agentID: String, name: String) async throws -> A2AContextSummary {
        let (session, gate) = lock.withLock {
            calls.append("createSession")
            createdNames.append(name)
            return (sessionToCreate, createGate)
        }
        if let gate {
            // Nothing ever arrives: the wait ends when the caller's task is cancelled, and the
            // call then fails the way the API client reports a cancelled call.
            for await _ in gate {}
            throw AgentChatError.cancelled
        }
        guard let session else { throw AgentChatError.unavailable }
        return session
    }

    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> AgentTurnStream {
        let script = lock.withLock {
            calls.append("streamTurn")
            streamedTurns.append(
                SentTurn(
                    contextID: sessionID, agentID: agentID, text: text,
                    messageID: messageID, metadata: [:]
                )
            )
            if turnScripts.count > 1 { return turnScripts.removeFirst() }
            return turnScripts.first ?? nextTurn
        }
        return agentTurnStream(for: script)
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> AgentTurnStream {
        let script = lock.withLock {
            calls.append("answerQuestion")
            answeredQuestions.append(
                AnsweredQuestion(sessionID: sessionID, agentID: agentID, request: request, answers: answers)
            )
            return nextTurn
        }
        return agentTurnStream(for: script)
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> AgentTurnStream {
        let script = lock.withLock {
            calls.append("subscribeToTurn")
            subscribedTaskIDs.append(taskID)
            return subscriptions.count > 1 ? subscriptions.removeFirst() : subscriptions.first ?? TurnScript()
        }
        return agentTurnStream(for: script)
    }

    @discardableResult
    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> AgentTurnState {
        let script = lock.withLock {
            calls.append("cancelTurn")
            cancelledRuns.append(CancelledRun(sessionID: sessionID, agentID: agentID, taskID: taskID))
            let held = cancelGate
            cancelGate = nil
            takenCancelRelease = held?.release
            return (error: cancelError, state: cancelState, gate: held?.stream)
        }
        if let gate = script.gate {
            for await _ in gate {}
        }
        if let error = script.error { throw error }
        return AgentTurnState(script.state)
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> AgentTranscript {
        let script = lock.withLock {
            calls.append("loadTranscript")
            let activity = transcriptActivity[sessionID] ?? nil
            return (error: transcriptError, entries: entryTranscripts[sessionID] ?? [], activity: activity)
        }
        if let error = script.error { throw error }
        return AgentTranscript(entries: script.entries, lastActivityAt: script.activity)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? {
        let answer = lock.withLock {
            calls.append("latestTaskStatus")
            activityChecks.append(after)
            return activityAnswers.count > 1 ? activityAnswers.removeFirst() : activityAnswers.first
        }
        if let error = answer?.error { throw error }
        return answer?.newest
    }

    func activeSessions(agentID: String) async throws -> [A2AActiveContext] {
        let script = lock.withLock {
            calls.append("activeSessions")
            activeSessionAgentIDs.append(agentID)
            inFlightActiveSessions += 1
            peakConcurrentActiveSessions = max(peakConcurrentActiveSessions, inFlightActiveSessions)
            let gate = activeSessionsGate
            let error = activeSessionsErrors[agentID] ?? activeSessionsErrors[Self.everyAgent]
            return (gate: gate, error: error, sessions: activeSessionsScript[agentID])
        }
        if let gate = script.gate { await gate.wait() }
        lock.withLock { inFlightActiveSessions -= 1 }
        if let error = script.error { throw error }
        return script.sessions ?? []
    }

    // MARK: - Conversion

    /// One turn event as the feature event the owner's stream carries.
    // One case per event: a flat table, so the limit is lifted here and nowhere else.
    // swiftlint:disable:next cyclomatic_complexity
    static func agentTurnEvent(from event: A2ATurnEvent) -> AgentTurnEvent {
        switch event {
        case .taskStarted(let id, let contextID):
            return .taskStarted(id: id, contextID: contextID)
        case .stateChanged(let state):
            return .stateChanged(AgentTurnState(state))
        case .statusTimestamp(let date):
            return .statusTimestamp(date)
        case .textAppended(let id, let text):
            return .textAppended(id: id, text: text)
        case .textReplaced(let id, let text):
            return .textReplaced(id: id, text: text)
        case .thoughtAppended(let id, let text):
            return .thoughtAppended(id: id, text: text)
        case .thoughtReplaced(let id, let text):
            return .thoughtReplaced(id: id, text: text)
        case .toolCall(let activity):
            return .toolCall(activity)
        case .toolResult(let activity):
            return .toolResult(activity)
        case .a2ui(let batch):
            return .a2ui(batch)
        case .part(let id, let part):
            switch part {
            case .text(let textPart):
                return .textReplaced(id: id, text: textPart.text)
            case .file:
                return .textReplaced(id: id, text: "")
            case .data(let dataPart):
                if A2ATurnEngine.isA2UIPart(dataPart) {
                    return .a2ui(A2ATurnEngine.a2uiBatch(id: "\(id)/a2ui", part: dataPart))
                }
                if let activity = A2ATurnEngine.toolActivity(partID: id, dataPart: dataPart) {
                    return activity.response == nil ? .toolCall(activity) : .toolResult(activity)
                }
                return .textReplaced(id: id, text: "")
            }
        case .message(let message):
            let id = message.messageID.isEmpty ? UUID().uuidString : message.messageID
            return .textReplaced(id: id, text: message.text)
        case .questionAsked(let request):
            return .questionAsked(request)
        case .usageReported(let usage):
            return .usageReported(usage)
        case .finished(let state):
            return .finished(AgentTurnState(state))
        case .failed(let error):
            return .failed(agentTurnError(from: error))
        }
    }

    /// The kagent error an A2A failure reads as on the owner's side.
    static func agentTurnError(from error: A2AError) -> AgentChatError {
        switch error {
        case .taskNotFound, .agentCardNotFound:
            return .notFound
        case .taskNotCancelable, .invalidParameters:
            return .failedPrecondition
        case .sendNotAccepted(let retryAfter):
            return .sendNotAccepted(retryAfter: retryAfter)
        case .authenticationRequired:
            return .unauthenticated
        case .permissionDenied:
            return .permissionDenied
        case .transportFailure, .serverError:
            return .unavailable
        case .timedOut:
            return .deadlineExceeded
        case .invalidURL:
            return .invalidConfiguration(.invalidServerURL)
        case .unsupportedOperation, .contentTypeNotSupported, .protocolVersionNotSupported,
             .unrecognisedError, .httpStatus, .invalidResponse, .unsupportedInterface:
            return .invalidResponse
        }
    }

    /// The A2A error a kagent failure reads as on the engine's side.
    static func a2aError(from error: AgentChatError) -> A2AError {
        switch error {
        case .unauthenticated:
            return .authenticationRequired
        case .permissionDenied:
            return .permissionDenied
        case .notFound:
            return .taskNotFound
        case .failedPrecondition:
            return .invalidParameters
        case .sendNotAccepted(let retryAfter):
            return .sendNotAccepted(retryAfter: retryAfter)
        case .unavailable, .deadlineExceeded, .cancelled, .invalidResponse, .invalidConfiguration, .unknown:
            return .transportFailure
        }
    }
}

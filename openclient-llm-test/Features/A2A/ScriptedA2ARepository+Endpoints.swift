//
//  ScriptedA2ARepository+Endpoints.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// The protocol's calls, answered from the scripts a test wrote.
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
                    contextID: request.message.contextID, agentID: agentID, text: request.message.text,
                    messageID: request.message.messageID, metadata: request.message.metadata
                )
            )
            if let answer = Self.answeredQuestion(in: request.message, agentID: agentID) {
                answeredQuestions.append(answer)
            }
            if turnScripts.count > 1 { return turnScripts.removeFirst() }
            return turnScripts.first ?? nextTurn
        }
        return a2aStream(for: script, contextID: request.message.contextID)
    }

    func subscribeToTask(id: String) async throws -> A2ATurnStream {
        let script = lock.withLock {
            calls.append("subscribeToTask")
            subscribedTaskIDs.append(id)
            return subscriptions.count > 1 ? subscriptions.removeFirst() : subscriptions.first ?? TurnScript()
        }
        return a2aStream(for: script, contextID: "")
    }

    func getTask(id: String, historyLength: Int?) async throws -> A2ATask {
        record("getTask")
        let answer = lock.withLock {
            getTaskIDs.append(id)
            return activityAnswers.count > 1 ? activityAnswers.removeFirst() : activityAnswers.first
        }
        if let error = answer?.error { throw error }
        return A2ATask(
            id: id, contextID: "",
            status: A2ATaskStatus(state: .working, message: nil, timestamp: answer?.newest ?? nil),
            artifacts: [], history: [], metadata: [:]
        )
    }

    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        if let after = query.statusTimestampAfter {
            let answer = lock.withLock {
                calls.append("latestTaskStatus")
                activityChecks.append(after)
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
        let script = lock.withLock {
            calls.append("listTasks")
            // A listing of every context is the chat list's read; one of a single context is a
            // transcript's.
            let gate = query.contextID.isEmpty ? listTasksGate : transcriptGate
            if query.contextID.isEmpty {
                listTasksGate = nil
                heldListTasksGate = gate
            } else {
                transcriptGate = nil
                heldTranscriptGate = gate
            }
            return (
                gate: gate,
                error: query.contextID.isEmpty ? listTasksError : transcriptError,
                tasks: query.contextID.isEmpty ? listedTasks : taskTranscripts[query.contextID] ?? []
            )
        }
        if let gate = script.gate {
            // The wait ends when the caller is cancelled or the test releases the gate.
            await withTaskCancellationHandler {
                await gate.wait()
            } onCancel: {
                Task { await gate.release() }
            }
            if Task.isCancelled {
                lock.withLock { cancelledListTasks += 1 }
                throw CancellationError()
            }
        }
        if let error = script.error { throw error }
        return script.tasks
    }

    @discardableResult
    func cancelTask(id: String) async throws -> A2ATask {
        let script = lock.withLock {
            calls.append("cancelTask")
            cancelledRuns.append(CancelledRun(taskID: id))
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

    // MARK: - Answers

    /// The question answer a sent message carries, when it carries one: the `ask_user_response`
    /// under kagent's human-in-the-loop extension, read the way the agent reads it.
    private static func answeredQuestion(in message: A2AMessage, agentID: String) -> AnsweredQuestion? {
        guard message.extensions.contains(KagentTurnEventMapper.humanInputExtensionURI),
              case .object(let payload)? = message.metadata[KagentTurnEventMapper.humanInputExtensionURI],
              case .string(let requestID)? = payload["id"],
              case .array(let entries)? = payload["answers"] else { return nil }
        let answers = entries.map { entry -> KagentQuestionAnswer in
            guard case .object(let fields) = entry, case .array(let values)? = fields["answer"] else {
                return .answered([])
            }
            let picked = values.compactMap { value -> String? in
                if case .string(let text) = value { return text }
                return nil
            }
            return picked == [KagentQuestionAnswer.skippedAnswer] ? .skipped : .answered(picked)
        }
        return AnsweredQuestion(
            contextID: message.contextID,
            request: KagentQuestionRequest(id: requestID, taskID: message.taskID, questions: []),
            answers: answers
        )
    }
}

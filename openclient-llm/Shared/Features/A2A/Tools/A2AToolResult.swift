//
//  A2AToolResult.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AToolResult

/// The output of `call_a2a_agent` and `a2a_task_status`.
nonisolated struct A2AToolResult: Codable, Equatable, Sendable {
    let taskId: String
    let contextId: String?
    let state: A2AToolTaskState
    let finalResponse: String?
    let artifacts: [A2AToolArtifact]
    let a2uiSurfaces: [A2AToolA2UIBatch]
    let inputRequired: A2AToolInputRequired?
    let openInAgentChat: Bool
    let error: A2AToolErrorInfo?
}

nonisolated extension A2AToolResult {
    /// Maps a task as it stands onto the tool result.
    init(task: A2ATask) {
        let state = A2AToolTaskState(task.status.state)
        let artifacts = task.artifacts.map(A2AToolArtifact.init(artifact:)).filter { !$0.isEmpty }
        var reply = AgentReply()
        for message in task.history + [task.status.message].compactMap({ $0 }) { reply.note(message) }
        self.init(
            taskId: task.id,
            contextId: task.contextID.isEmpty ? nil : task.contextID,
            state: state,
            finalResponse: Self.finalResponse(state: state, artifacts: artifacts, messageText: reply.text),
            artifacts: artifacts,
            a2uiSurfaces: task.artifacts
                .flatMap { KagentTurnEventMapper.a2uiBatches(in: $0) }
                .map(A2AToolA2UIBatch.init(batch:)),
            inputRequired: A2ATurnEventMapper.questionRequest(in: task.status, taskID: task.id)
                .map(A2AToolInputRequired.init(request:)),
            openInAgentChat: state.isOpenable,
            error: nil
        )
    }

    /// Folds a turn's events, as `A2ATurnEventMapper` produces them, into the tool result.
    static func fold(_ events: [A2ATurnEvent]) -> A2AToolResult {
        var turn = FoldedTurn()
        for event in events {
            turn.note(event)
        }
        return turn.makeResult()
    }

    /// The result of a call that failed before or outside a turn, such as a refused permission,
    /// an unknown agent, or a send the transport could not deliver.
    init(error: any Error, taskId: String = "", contextId: String? = nil) {
        let toolError = error as? A2AToolError ?? A2AToolError(error)
        self.init(
            taskId: taskId,
            contextId: contextId,
            state: toolError == .cancelled ? .cancelled : .failed,
            finalResponse: nil,
            artifacts: [],
            a2uiSurfaces: [],
            inputRequired: nil,
            openInAgentChat: false,
            error: toolError.info
        )
    }

    /// The result of a wait that ended before the turn did. The agent's task goes on, so the ids,
    /// the state it was last seen in, and what it produced so far are kept. A turn that settled
    /// just then is a finished one.
    static func timedOut(after events: [A2ATurnEvent]) -> A2AToolResult {
        let seen = fold(events)
        let hasSettled = events.contains { event in
            if case .finished = event { return true }
            return false
        }
        guard !hasSettled, seen.error == nil else { return seen }
        guard !seen.taskId.isEmpty else {
            return A2AToolResult(error: A2AToolError.timeout, contextId: seen.contextId)
        }
        return A2AToolResult(
            taskId: seen.taskId,
            contextId: seen.contextId,
            state: seen.state,
            finalResponse: nil,
            artifacts: seen.artifacts,
            a2uiSurfaces: seen.a2uiSurfaces,
            inputRequired: nil,
            openInAgentChat: seen.openInAgentChat,
            error: A2AToolError.timeout.info
        )
    }

    /// The result of a turn, naming the task and context its message was sent to when the turn
    /// ended before the agent named them. A wait that ran out says nothing about the task, so a
    /// known one stays in the state it was last seen in. A direct reply runs as no task and is
    /// given none.
    func naming(taskId sentTaskID: String, contextId sentContextID: String, lastState: A2AToolTaskState) -> Self {
        let isDirectReply = taskId.isEmpty && error == nil && state == .completed
        let isTaskFromMessage = taskId.isEmpty && !isDirectReply && !sentTaskID.isEmpty
        let hasTimedOut = error?.code == A2AToolError.timeout.code
        let state = isTaskFromMessage && hasTimedOut ? lastState : state
        return A2AToolResult(
            taskId: isTaskFromMessage ? sentTaskID : taskId,
            contextId: contextId ?? (sentContextID.isEmpty ? nil : sentContextID),
            state: state,
            finalResponse: finalResponse,
            artifacts: artifacts,
            a2uiSurfaces: a2uiSurfaces,
            inputRequired: inputRequired,
            openInAgentChat: state.isOpenable,
            error: error
        )
    }

    /// What the agent answered with, once it has stopped. A finished task answers with its
    /// artifacts' text and then its last message, unless that repeats an artifact: an artifact of
    /// an earlier turn must not hide what the agent said to close this one. A task that waits or
    /// failed says why in its message, which comes first; what it produced stays in `artifacts`.
    fileprivate static func finalResponse(
        state: A2AToolTaskState, artifacts: [A2AToolArtifact], messageText: String?
    ) -> String? {
        let texts = artifacts
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let artifactText = texts.joined(separator: "\n\n")
        let answer = artifactText.isEmpty ? nil : artifactText
        switch state {
        case .working: return nil
        case .inputRequired, .failed: return messageText ?? answer
        case .completed, .cancelled:
            guard let answer, let messageText else { return answer ?? messageText }
            let isRepeated = messageText == answer || texts.contains(messageText)
            return isRepeated ? answer : answer + "\n\n" + messageText
        }
    }
}

// MARK: - AgentReply

/// The agent's latest message since the user last wrote. A task's history repeats what the user
/// sent and what the agent said in earlier turns, and none of that answers this one.
private nonisolated struct AgentReply {
    private(set) var text: String?

    mutating func note(_ message: A2AMessage) {
        guard message.role != .user else {
            text = nil
            return
        }
        let said = KagentTurnEventMapper.text(of: message.parts).trimmingCharacters(in: .whitespacesAndNewlines)
        if !said.isEmpty { text = said }
    }
}

// MARK: - FoldedTurn

/// The state a folded turn accumulates while its events arrive, and the result it makes at the end.
private nonisolated struct FoldedTurn {
    /// The content of one artifact. A part keeps its id, so one told of again replaces itself.
    struct Artifact {
        let id: String
        var text = ""
        var parts: [(id: String, part: A2APart)] = []
    }

    var taskID = ""
    var contextID: String?
    var state = A2AToolTaskState.working
    var artifacts: [Artifact] = []
    var reply = AgentReply()
    var surfaces: [A2AToolA2UIBatch] = []
    var inputRequired: A2AToolInputRequired?
    var error: A2AToolErrorInfo?

    mutating func note(_ event: A2ATurnEvent) {
        switch event {
        case .taskStarted(let id, let context):
            taskID = id
            contextID = context.isEmpty ? nil : context
        case .stateChanged(let taskState), .finished(let taskState):
            state = A2AToolTaskState(taskState)
        case .statusTimestamp, .usageReported, .toolCall, .toolResult, .thoughtAppended, .thoughtReplaced:
            break
        case .textAppended(let id, let text):
            noteText(id, text, appending: true)
        case .textReplaced(let id, let text):
            noteText(id, text, appending: false)
        case .a2ui(let batch):
            noteSurfaces(A2AToolA2UIBatch(batch: batch))
        case .part(let id, let part):
            notePart(id, part)
        case .message(let message):
            noteMessage(message)
        case .questionAsked(let request):
            inputRequired = A2AToolInputRequired(request: request)
        case .failed(let failure):
            noteFailure(failure)
        }
    }

    func makeResult() -> A2AToolResult {
        let artifacts = artifacts
            .map { A2AToolArtifact(artifactId: $0.id, name: "", text: $0.text, parts: $0.parts.map(\.part)) }
            .filter { !$0.isEmpty }
        // A turn that broke off has no final answer. What arrived before stays in `artifacts`.
        let finalResponse = error == nil
            ? A2AToolResult.finalResponse(state: state, artifacts: artifacts, messageText: reply.text)
            : nil
        return A2AToolResult(
            taskId: taskID,
            contextId: contextID,
            state: state,
            finalResponse: finalResponse,
            artifacts: artifacts,
            a2uiSurfaces: surfaces,
            inputRequired: inputRequired,
            openInAgentChat: state.isOpenable,
            error: error
        )
    }

    // MARK: - Private

    /// Giving up on a wait does not end the task, which stays in the state it was seen in.
    private mutating func noteFailure(_ failure: A2AError) {
        error = A2AToolError(a2a: failure).info
        if failure != .timedOut || taskID.isEmpty { state = .failed }
    }

    private mutating func artifactIndex(_ id: String) -> Int {
        if let index = artifacts.firstIndex(where: { $0.id == id }) { return index }
        artifacts.append(Artifact(id: id))
        return artifacts.count - 1
    }

    private mutating func noteText(_ id: String, _ text: String, appending: Bool) {
        // The turn mapper sends the agent's reasoning as text under an id of its own.
        guard !id.hasSuffix("/thought") else { return }
        let index = artifactIndex(id)
        artifacts[index].text = appending ? artifacts[index].text + text : text
    }

    /// A part's id is its artifact's id and its place in it, as `AgentTranscriptID.tool` writes it.
    private mutating func notePart(_ id: String, _ part: A2APart) {
        let artifactID = id.lastIndex(of: "/").map { String(id[..<$0]) } ?? id
        let index = artifactIndex(artifactID)
        if let known = artifacts[index].parts.firstIndex(where: { $0.id == id }) {
            artifacts[index].parts[known].part = part
        } else {
            artifacts[index].parts.append((id, part))
        }
    }

    private mutating func noteSurfaces(_ batch: A2AToolA2UIBatch) {
        if let known = surfaces.firstIndex(where: { $0.id == batch.id }) {
            surfaces[known] = batch
        } else {
            surfaces.append(batch)
        }
    }

    private mutating func noteMessage(_ message: A2AMessage) {
        reply.note(message)
        if message.taskID.isEmpty {
            // A streamed direct reply runs as no task: the mapper names the turn by the message.
            if taskID == message.messageID { taskID = "" }
        } else if taskID.isEmpty {
            taskID = message.taskID
        }
        if contextID == nil, !message.contextID.isEmpty { contextID = message.contextID }
    }
}

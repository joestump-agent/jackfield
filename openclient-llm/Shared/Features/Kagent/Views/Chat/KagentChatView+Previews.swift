//
//  KagentChatView+Previews.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

#if DEBUG
import SwiftUI

// MARK: - Previews

@MainActor
private let previewAgent = KagentAgentSummary(
    id: "kagent/coder", namespace: "kagent", name: "coder", description: "Writes code", modelName: "gpt"
)

/// An agent chat session with a seeded transcript, for the chat previews.
@MainActor
private func previewChatSession(
    session: KagentSessionSummary? = nil,
    entries: [KagentTranscriptEntry],
    repository: PreviewA2ARepository = PreviewA2ARepository()
) -> KagentChatSession {
    let engine = A2ATurnEngine(
        agent: previewAgent, session: session, repository: repository, isSignedIn: { true }
    )
    engine.load(entries)
    return KagentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: previewAgent)
}

@MainActor
private func previewChatSession(isStreaming: Bool) -> KagentChatSession {
    let repository = PreviewA2ARepository()
    let engine = A2ATurnEngine(
        agent: previewAgent, repository: repository, isSignedIn: { true }
    )
    engine.load([
        .message(id: "u-1", role: .user, text: "What is the weather in **Oslo**?"),
        .thought(id: "c/thought", text: "The user wants current weather. I should look it up."),
        .tool(KagentToolActivity(
            id: "c/0", callID: "call-1", name: "get_weather", arguments: #"{"city":"Oslo"}"#, response: nil
        )),
        .tool(KagentToolActivity(
            id: "r/0", callID: "call-1", name: "get_weather",
            arguments: #"{"temp":4}"#, response: #"{"temp":4,"sky":"snow"}"#
        )),
        .message(id: "a-1", role: .agent, text: "It is **4°C** and snowing.\n\n- Bring a coat\n- Leave early"),
        .message(id: "u-2", role: .user, text: "Write a script for that."),
        .message(id: "a-2", role: .agent, text: "```swift\nlet temp = 4\nprint(\"It is \\(temp)°C\")\n```"),
        .message(id: "a-checkpoint", role: .agent, text: """
            ## Key insights
            - The weather tool takes a city name, not coordinates.

            <compaction_info replaced_messages="72" replaced_tokens="119263">
            This checkpoint replaces 72 earlier messages (~119263 tokens).
            </compaction_info>
            """),
        .message(id: "u-3", role: .user, text: "Is the repository clean?"),
        .tool(KagentToolActivity(
            id: "b/0", callID: "bash-1", name: "Bash",
            arguments: #"{"command":"git status -sb","description":"Show working tree status"}"#,
            response: #"{"result":"On branch main\n M README.md"}"#
        )),
        .tool(KagentToolActivity(
            id: "b/1", callID: "bash-2", name: "Bash",
            arguments: #"{"command":"git diff --stat"}"#,
            response: #"{" README.md | 2 +-\n 1 file changed, 1 insertion(+), 1 deletion(-)"}"#
        )),
        .message(id: "a-3", role: .agent, text: "One file changed: `README.md`.")
    ])
    if isStreaming {
        repository.keepsStreamOpen = true
        engine.send(.draftChanged("And a test?"))
        engine.send(.sendTapped)
    }
    engine.send(.draftChanged("Draft text"))
    return KagentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: previewAgent)
}

@MainActor
private func previewQuestionChatSession() -> KagentChatSession {
    let session = previewChatSession(entries: [
        .message(id: "u-1", role: .user, text: "Order me a pizza."),
        .tool(KagentToolActivity(
            id: "c/0", callID: "call-1", name: "ask_user", arguments: #"{"questions":[]}"#, response: nil
        )),
        .questionAsked(KagentQuestionRequest(id: "request-1", taskID: "task-1", questions: [
            KagentQuestion(prompt: "Which size?", choices: ["Small", "Large"], allowsMultiple: false),
            KagentQuestion(
                prompt: "Which toppings?", choices: ["Cheese", "Olives", "Basil"], allowsMultiple: true
            )
        ]))
    ])
    session.engine.isQuestionPresented = true
    return session
}

#Preview("Kagent chat") {
    NavigationStack {
        ChatView(agentChat: previewChatSession(isStreaming: false))
    }
}

#Preview("Kagent chat, wide") {
    NavigationStack {
        ChatView(agentChat: previewChatSession(isStreaming: false))
    }
    .frame(width: 900, height: 700)
}

#Preview("Kagent chat, question waiting") {
    NavigationStack {
        ChatView(agentChat: previewQuestionChatSession())
    }
}

/// A chat reopened on a session whose lifecycle the chat must reflect. The transcript arrives with
/// the first appearance, loaded from the preview repository.
@MainActor
private func previewLifecycleChatSession(_ session: KagentSessionSummary) -> KagentChatSession {
    previewChatSession(
        session: session,
        entries: [
            .message(id: "u-1", role: .user, text: "Summarize the incident."),
            .message(id: "a-1", role: .agent, text: "The runtime crashed on the model call.")
        ]
    )
}

/// A session summary with the agent the previews chat with, dated so lists keep their order.
nonisolated private func previewSession(
    _ id: String, name: String, state: KagentSessionState,
    operation: KagentSessionOperation = .noOperation, failureMessage: String? = nil
) -> KagentSessionSummary {
    KagentSessionSummary(
        id: id, agentID: "kagent/coder", name: name, state: state, operation: operation,
        updatedAt: Date().addingTimeInterval(-3_600), failureMessage: failureMessage
    )
}

#Preview("Kagent chat, new") {
    NavigationStack {
        ChatView(agentChat: previewChatSession(entries: []))
    }
}

#Preview("Kagent chat, session failed") {
    NavigationStack {
        ChatView(agentChat: previewLifecycleChatSession(previewSession(
            "s-failed", name: "Incident review", state: .failed,
            failureMessage: "the runtime pod was evicted after the node ran out of memory, and its "
                + "last snapshot was lost after the model call had streamed half of its reply back"
        )))
    }
}

#Preview("Kagent chat, session restoring") {
    NavigationStack {
        ChatView(agentChat: previewLifecycleChatSession(previewSession(
            "s-restoring", name: "Crashed once", state: .failed, operation: .revert,
            failureMessage: "the runtime exited with code 137"
        )))
    }
}

#Preview("Kagent chat, session deleting") {
    NavigationStack {
        ChatView(agentChat: previewLifecycleChatSession(previewSession(
            "s-deleting", name: "Old notes", state: .deleting, operation: .delete
        )))
    }
}

#Preview("Kagent chat, session deleted") {
    NavigationStack {
        ChatView(agentChat: previewLifecycleChatSession(previewSession(
            "s-deleted", name: "Gone", state: .deleted
        )))
    }
}

#Preview("Kagent chat, session state unknown keeps its composer") {
    NavigationStack {
        ChatView(agentChat: previewLifecycleChatSession(previewSession(
            "s-unknown", name: "Unreadable state", state: .unknown
        )))
    }
}

#Preview("Kagent chat, session suspended keeps its composer") {
    NavigationStack {
        ChatView(agentChat: previewLifecycleChatSession(previewSession(
            "s-suspended", name: "Quiet thread", state: .suspended
        )))
    }
}

/// Streams nothing and lists a session in every lifecycle state. The agent chat list previews use
/// it too.
final class PreviewKagentRepository: KagentRepository, @unchecked Sendable {
    // Safety: the script is written only while building a preview, before any call is made,
    // and never afterwards.
    var nextTurnEvents: [A2ATurnEvent]?
    var keepsStreamOpen = false
    /// The transcript a reopened session's preview shows.
    var transcriptToLoad: [KagentTranscriptEntry] = []

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] { [] }

    func getAgent(id: String) async throws -> KagentAgentDetail { throw KagentError.notFound }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] {
        [
            previewSession("s-1", name: "Weather in Oslo", state: .ready),
            previewSession("s-2", name: "Draft the release", state: .creating, operation: .create),
            previewSession("s-3", name: "Refactor the store", state: .suspended, operation: .resume),
            previewSession(
                "s-4", name: "", state: .failed,
                failureMessage: "the runtime exited with code 137 after the node ran out of memory"
            ),
            previewSession("s-5", name: "Old notes", state: .deleting, operation: .delete),
            previewSession("s-6", name: "Order a pizza", state: .ready)
        ]
    }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] {
        [
            KagentActiveSession(sessionID: "s-1", state: .working),
            KagentActiveSession(sessionID: "s-6", state: .inputRequired)
        ]
    }

    func getSession(id: String) async throws -> KagentSessionSummary { throw KagentError.notFound }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: "s-3", agentID: agentID, name: name, state: .ready, updatedAt: Date(), failureMessage: nil
        )
    }

    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> KagentTurnStream {
        let keepsOpen = keepsStreamOpen
        return KagentTurnStream(cancel: {}) { continuation in
            guard keepsOpen else {
                continuation.finish()
                return
            }
            // Hold the stream open for the streaming preview until it is cancelled.
            try? await Task.sleep(nanoseconds: 3_600_000_000_000_000)
        }
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        KagentTurnStream(cancel: {}) { continuation in
            continuation.yield(.finished(.completed))
            continuation.finish()
        }
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        KagentTurnStream(cancel: {}) { continuation in
            continuation.yield(.taskStarted(id: taskID, contextID: sessionID))
            continuation.yield(.finished(.completed))
            continuation.finish()
        }
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        .cancelled
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        KagentTranscript(entries: transcriptToLoad, lastActivityAt: nil)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? { nil }
}

/// The agent's A2A data access for previews: answers a turn with the scripted events, or with
/// nothing at all, and lists the tasks a reopened session shows.
final class PreviewA2ARepository: A2ARepository, KagentRepository, @unchecked Sendable {
    // Safety: the script is written only while building a preview, before any call is made,
    // and never afterwards.
    var nextTurnEvents: [A2ATurnEvent] = []
    var keepsStreamOpen = false
    /// The tasks a reopened session's preview lists.
    var tasksToLoad: [A2ATask] = []

    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult {
        .message(
            A2AMessage(
                messageID: UUID().uuidString, contextID: request.message.contextID,
                taskID: request.message.taskID, role: .agent, parts: request.message.parts,
                metadata: [:], extensions: [], referenceTaskIDs: []
            )
        )
    }

    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        turnStream()
    }

    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        turnStream()
    }

    func subscribeToTask(id: String) async throws -> A2ATurnStream {
        turnStream()
    }

    func getTask(id: String, historyLength: Int?) async throws -> A2ATask {
        A2ATask(
            id: id, contextID: "", status: A2ATaskStatus(state: .completed, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
    }

    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        tasksToLoad
    }

    @discardableResult
    func cancelTask(id: String) async throws -> A2ATask {
        A2ATask(
            id: id, contextID: "", status: A2ATaskStatus(state: .canceled, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
    }

    private func turnStream() -> A2ATurnStream {
        let events = nextTurnEvents
        let keepsOpen = keepsStreamOpen
        return A2ATurnStream { continuation in
            for event in events { continuation.yield(event) }
            guard keepsOpen else { return }
        }
    }

    // MARK: - KagentRepository

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] { [] }

    func getAgent(id: String) async throws -> KagentAgentDetail { throw KagentError.notFound }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] {
        [previewSession("s-1", name: "Weather in Oslo", state: .ready)]
    }

    func getSession(id: String) async throws -> KagentSessionSummary { throw KagentError.notFound }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: "s-3", agentID: agentID, name: name, state: .ready, updatedAt: Date(), failureMessage: nil
        )
    }

    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> KagentTurnStream {
        let keepsOpen = keepsStreamOpen
        return KagentTurnStream(cancel: {}) { continuation in
            guard keepsOpen else {
                continuation.finish()
                return
            }
            // Hold the stream open for the streaming preview until it is cancelled.
            try? await Task.sleep(nanoseconds: 3_600_000_000_000_000)
        }
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        KagentTurnStream(cancel: {}) { continuation in
            continuation.yield(.finished(.completed))
            continuation.finish()
        }
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        KagentTurnStream(cancel: {}) { continuation in
            continuation.yield(.taskStarted(id: taskID, contextID: sessionID))
            continuation.yield(.finished(.completed))
            continuation.finish()
        }
    }

    @discardableResult
    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        .cancelled
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        KagentTranscript(entries: [], lastActivityAt: nil)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? { nil }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] {
        [KagentActiveSession(sessionID: "s-1", state: .working)]
    }
}
#endif

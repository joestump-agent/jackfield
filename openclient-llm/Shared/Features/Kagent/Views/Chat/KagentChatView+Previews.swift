//
//  KagentChatView+Previews.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

#if DEBUG
import Connect
import SwiftUI

/// A transcript with every kind of row, filled from a scripted repository.
@MainActor
private func previewViewModel(isStreaming: Bool = false) -> KagentChatViewModel {
    let repository = PreviewKagentRepository()
    let viewModel = KagentChatViewModel(
        agent: KagentAgentSummary(
            id: "kagent/coder", namespace: "kagent", name: "coder", description: "Writes code", modelName: "gpt"
        ),
        repository: repository,
        isSignedIn: { true }
    )
    viewModel.load([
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
            response: #"{"result":" README.md | 2 +-\n 1 file changed, 1 insertion(+), 1 deletion(-)"}"#
        )),
        .message(id: "a-3", role: .agent, text: "One file changed: `README.md`.")
    ])
    if isStreaming {
        repository.nextTurnEvents = nil
        repository.keepsStreamOpen = true
        viewModel.send(.draftChanged("And a test?"))
        viewModel.send(.sendTapped)
    }
    viewModel.send(.draftChanged("Draft text"))
    return viewModel
}

/// A session read back while its agent waits for an answer.
@MainActor
private func previewQuestionViewModel() -> KagentChatViewModel {
    let viewModel = KagentChatViewModel(
        agent: KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder"),
        repository: PreviewKagentRepository(),
        isSignedIn: { true }
    )
    viewModel.load([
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
    return viewModel
}

#Preview("Kagent chat") {
    NavigationStack {
        KagentChatView(viewModel: previewViewModel())
    }
}

#Preview("Kagent chat, wide") {
    NavigationStack {
        KagentChatView(viewModel: previewViewModel())
    }
    .frame(width: 900, height: 700)
}

#Preview("Kagent chat, question waiting") {
    NavigationStack {
        KagentChatView(viewModel: previewQuestionViewModel())
    }
}

#Preview("Kagent chat, new") {
    NavigationStack {
        KagentChatView(viewModel: KagentChatViewModel(
            agent: KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder"),
            repository: PreviewKagentRepository(),
            isSignedIn: { true }
        ))
    }
}

#Preview("Kagent history") {
    KagentChatHistoryView(
        viewModel: KagentChatViewModel(
            agent: KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder"),
            repository: PreviewKagentRepository(),
            isSignedIn: { true }
        ),
        isPresented: .constant(true)
    )
}

/// Streams nothing and lists two sessions.
private final class PreviewKagentRepository: KagentRepository, @unchecked Sendable {
    // Safety: `nextTurnEvents` and `keepsStreamOpen` are written only while building a preview,
    // before any call is made, and never afterwards.
    var nextTurnEvents: [KagentTurnEvent]?
    var keepsStreamOpen = false

    func currentUser() async throws -> KagentUser { KagentUser(id: "user-1", label: "joe") }

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] { [] }

    func getAgent(id: String) async throws -> KagentAgentDetail { throw KagentError.notFound }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] {
        [
            KagentSessionSummary(
                id: "s-1", agentID: "kagent/coder", name: "Weather in Oslo", state: .ready,
                updatedAt: Date().addingTimeInterval(-3_600), failureMessage: nil
            ),
            KagentSessionSummary(
                id: "s-2", agentID: "kagent/coder", name: "", state: .ready,
                updatedAt: Date().addingTimeInterval(-86_400 * 3), failureMessage: nil
            )
        ]
    }

    func getSession(id: String) async throws -> KagentSessionSummary { throw KagentError.notFound }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: "s-3", agentID: agentID, name: name, state: .ready, updatedAt: Date(), failureMessage: nil
        )
    }

    func streamTurn(sessionID: String, agentID: String, text: String) async throws -> KagentTurnStream {
        let keepsOpen = keepsStreamOpen
        return KagentTurnStream(
            responses: AsyncStream { continuation in
                guard keepsOpen else {
                    continuation.finish()
                    return
                }
            },
            cancel: {}
        )
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        .cancelled
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> [KagentTranscriptEntry] { [] }
}
#endif

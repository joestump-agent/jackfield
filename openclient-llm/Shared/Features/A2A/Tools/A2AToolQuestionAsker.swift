//
//  A2AToolQuestionAsker.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AToolQuestionAsker

/// Puts what the A2A tools need from the user to the chat's question sheet: the permission to call
/// an agent, and the questions an agent asks. The sheet holds one question at a time and a new one
/// cancels the one on it, while the calls of a round run side by side, so the questions wait here
/// for their turn.
@MainActor
final class A2AToolQuestionAsker {
    private static let maximumNameLength = 200
    private static let maximumIDLength = 200
    /// The most of a message the permission question shows, which is as much as `ask_user` may ask.
    static let maximumMessageLength = UserQuestionContent.maximumPromptLength

    private let responder: any UserQuestionResponding
    private var lastQuestion: Task<Void, Never>?

    init(responder: any UserQuestionResponding) {
        self.responder = responder
    }

    /// Whether the user allows this request to the agent, which the question spells out: the model
    /// wrote it, and it leaves the chat. Skipping the question allows nothing.
    /// - throws: `CancellationError` when the question was abandoned, which is no refusal.
    func askPermission(agentName: String, request: A2AToolRequest) async throws -> Bool {
        let allow = String(localized: "Allow")
        let reply = try await ask(UserQuestionContent(
            prompt: Self.permissionPrompt(agentName: Self.displayName(agentName), request: request),
            choices: [allow, String(localized: "Deny")],
            allowsFreeText: false
        ))
        return reply == .answered(allow)
    }

    /// The user's answers to an agent's questions, one per question and in their order, as the
    /// agent expects them.
    func answers(to request: A2AToolInputRequired, agentName: String) async throws -> [KagentQuestionAnswer] {
        var answers: [KagentQuestionAnswer] = []
        for question in request.questions {
            let reply = try await ask(UserQuestionContent(
                prompt: String(localized: "\(Self.displayName(agentName)) asks:") + "\n" + question.prompt,
                choices: question.choices,
                allowsFreeText: true,
                allowsMultipleChoices: question.allowsMultiple
            ))
            guard case .answered(let text) = reply else {
                answers.append(.skipped)
                continue
            }
            // The sheet answers a question with several choices with one of them per line.
            answers.append(.answered(
                question.allowsMultiple ? text.components(separatedBy: "\n").filter { !$0.isEmpty } : [text]
            ))
        }
        return answers
    }

    // MARK: - Private

    private func ask(_ content: UserQuestionContent) async throws -> UserQuestionReply {
        let previous = lastQuestion
        let responder = responder
        // The turn's time budget does not run while the user is asked.
        let timeoutController = AgentTimeoutController.current
        let asking = Task {
            await previous?.value
            try Task.checkCancellation()
            await timeoutController?.pause()
            let reply: Result<UserQuestionReply, any Error>
            do {
                reply = .success(try await responder.answer(UserQuestion(
                    id: UUID(),
                    toolCallId: UUID().uuidString,
                    toolName: A2AToolName.callAgent.rawValue,
                    content: content
                )))
            } catch {
                reply = .failure(error)
            }
            // Resumed before the next question may start, so that it cannot undo that one's pause.
            await timeoutController?.resume()
            return try reply.get()
        }
        lastQuestion = Task { _ = try? await asking.value }
        return try await withTaskCancellationHandler {
            try await asking.value
        } onCancel: {
            asking.cancel()
        }
    }

    private static func permissionPrompt(agentName: String, request: A2AToolRequest) -> String {
        switch request {
        case .call(let input):
            // The ids are the model's too, and they are sent with the message.
            let ids = [
                input.taskId.flatMap { $0.isEmpty ? nil : taskLine($0) },
                input.contextId.flatMap { $0.isEmpty ? nil : String(localized: "Context: \(displayID($0))") }
            ].compactMap { $0 }
            return ([String(localized: "Allow \(agentName) to run?"), messageText(input.message)] + ids)
                .joined(separator: "\n\n")
        case .readTask(let id):
            return String(localized: "Allow reading a task from \(agentName)?") + "\n\n" + taskLine(id)
        case .cancelTask(let id):
            return String(localized: "Allow cancelling a task of \(agentName)?") + "\n\n" + taskLine(id)
        }
    }

    /// The message under a line that says what it is. That line also says when the message was
    /// shortened: it comes first, where the message itself cannot imitate it or push it away.
    private static func messageText(_ message: String) -> String {
        guard message.count > maximumMessageLength else {
            return String(localized: "Message it will receive:") + "\n" + MCPDisplayText.escapedForCodeDisplay(message)
        }
        let title = String(localized: """
        Message it will receive, shortened to the first \(maximumMessageLength) of \(message.count) characters:
        """)
        let shown = String(message.prefix(maximumMessageLength))
        return title + "\n" + MCPDisplayText.escapedForCodeDisplay(shown) + "…"
    }

    private static func taskLine(_ id: String) -> String {
        String(localized: "Task: \(displayID(id))")
    }

    /// An id on one line, with anything hidden in it made visible.
    private static func displayID(_ id: String) -> String {
        let shown = id.prefix(maximumIDLength).components(separatedBy: .newlines).joined(separator: " ")
        return MCPDisplayText.escapedForCodeDisplay(shown) + (id.count > maximumIDLength ? "…" : "")
    }

    /// An agent names itself, so its name takes one short line of the question.
    private static func displayName(_ name: String) -> String {
        let line = UserQuestion.displayText(name).components(separatedBy: .newlines).joined(separator: " ")
        return String(line.prefix(maximumNameLength))
    }
}

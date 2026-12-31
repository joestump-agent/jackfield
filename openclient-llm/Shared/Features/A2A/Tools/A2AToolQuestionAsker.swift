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

    private let responder: any UserQuestionResponding
    private var lastQuestion: Task<Void, Never>?

    init(responder: any UserQuestionResponding) {
        self.responder = responder
    }

    /// Whether the user allows a call to the agent. Skipping the question allows nothing.
    /// - throws: `CancellationError` when the question was abandoned, which is no refusal.
    func askPermission(agentName: String) async throws -> Bool {
        let allow = String(localized: "Allow")
        let reply = try await ask(UserQuestionContent(
            prompt: String(localized: "Allow \(Self.displayName(agentName)) to run?"),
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

    /// An agent names itself, so its name takes one short line of the question.
    private static func displayName(_ name: String) -> String {
        let line = UserQuestion.displayText(name).components(separatedBy: .newlines).joined(separator: " ")
        return String(line.prefix(maximumNameLength))
    }
}

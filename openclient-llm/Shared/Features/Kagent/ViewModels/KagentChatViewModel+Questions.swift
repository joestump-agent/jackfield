//
//  KagentChatViewModel+Questions.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The questions an agent asks with kagent's `ask_user`. The turn that asks is parked on the
/// server and its stream has ended, so a question can wait for as long as the session exists.
/// The questions of one request are asked one at a time and answered together.
extension KagentChatViewModel {
    // MARK: - Types

    /// What the user does with a question the agent asked.
    enum QuestionEvent {
        /// The row of a waiting question asked for the question to be shown.
        case answerTapped
        /// The user answered the question on screen: the choices picked and what was typed.
        case submitted([String])
        case skipped
    }

    // MARK: - State

    /// The question on screen: the first one of the waiting request without an answer.
    var currentQuestion: UserQuestion? {
        guard let request = pendingQuestion, questionAnswers.count < request.questions.count else { return nil }
        let index = questionAnswers.count
        let question = request.questions[index]
        return UserQuestion(
            id: KagentChatBlockView.uuid(for: "\(request.id)/\(index)"),
            toolCallId: request.id,
            toolName: KagentTurnEventMapper.askUserToolName,
            content: UserQuestionContent(
                prompt: question.prompt,
                choices: question.choices,
                // kagent takes any text as an answer, whatever choices the agent offered.
                allowsFreeText: true,
                allowsMultipleChoices: question.allowsMultiple
            )
        )
    }

    /// Where the question on screen stands among those of its request, when there are several.
    var questionProgress: (number: Int, count: Int)? {
        guard let request = pendingQuestion, request.questions.count > 1 else { return nil }
        return (min(questionAnswers.count + 1, request.questions.count), request.questions.count)
    }

    // MARK: - Input functions

    func send(_ event: QuestionEvent) {
        switch event {
        case .answerTapped:
            guard isWaitingForAnswer else { return }
            isQuestionPresented = true
        case .submitted(let values):
            let answer = values
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { String($0.prefix(UserQuestionContent.maximumAnswerLength)) }
            guard !answer.isEmpty else { return }
            record(.answered(answer))
        case .skipped:
            record(.skipped)
        }
    }

    // MARK: - Turn

    /// Takes the questions a turn asked. They are answered once the turn's stream has ended.
    func ask(_ request: KagentQuestionRequest) {
        pendingQuestion = request
        questionAnswers = []
        isQuestionPresented = false
    }

    func resetQuestion() {
        pendingQuestion = nil
        questionAnswers = []
        isQuestionPresented = false
    }

    /// Stops the run of a turn that waits for an answer, which no stream is open for.
    func stopWaitingForAnswer() {
        guard isWaitingForAnswer, let request = pendingQuestion, let sessionID = session?.id else { return }
        resetQuestion()
        endOpenToolRows()
        appendTurnEnded(.cancelled)
        let repository = repository
        let a2aRepository = a2aRepository
        let agentID = agent.id
        let generation = turnGeneration
        Task { [weak self] in
            do {
                if let a2aRepository {
                    _ = try await a2aRepository.cancelTask(id: request.taskID)
                } else {
                    try await repository.cancelTurn(sessionID: sessionID, agentID: agentID, taskID: request.taskID)
                }
            } catch KagentError.notFound, KagentError.failedPrecondition {
                // The run had already ended: there is nothing left to stop.
            } catch {
                guard let self, self.turnGeneration == generation else { return }
                self.appendFailure(String(localized: "The agent may still be running on the server."))
            }
        }
    }

    // MARK: - Private

    /// Keeps the answer to the question on screen, and sends them all once the last is in. A
    /// session that refuses messages is not sent an answer either, as the composer sends it nothing.
    private func record(_ answer: KagentQuestionAnswer) {
        guard isWaitingForAnswer, let request = pendingQuestion, currentQuestion != nil,
              !sessionRefusesMessages else { return }
        questionAnswers.append(answer)
        guard questionAnswers.count == request.questions.count else { return }
        let answers = questionAnswers
        resetQuestion()
        let a2aRepository = a2aRepository
        beginTurn(showing: KagentQuestionAnswer.text(answers)) { repository, sessionID, agentID in
            if let a2aRepository {
                // The answer rides the HITL extension's metadata: one entry per question, in the
                // request's order, under the extension's key.
                let metadata = KagentTurnEventMapper.answerMetadata(
                    requestID: request.id, answers: answers.map(\.values)
                )
                let message = A2AMessage(
                    messageID: UUID().uuidString, contextID: sessionID, taskID: request.taskID,
                    text: KagentQuestionAnswer.text(answers), metadata: metadata,
                    extensions: [KagentTurnEventMapper.humanInputExtensionURI]
                )
                return try await Self.kagentTurnStream(from: a2aRepository.startTurn(A2ASendRequest(message)))
            }
            return try await repository.answerQuestion(
                sessionID: sessionID, agentID: agentID, request: request, answers: answers
            )
        }
    }
}

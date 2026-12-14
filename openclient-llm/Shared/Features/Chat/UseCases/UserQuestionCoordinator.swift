//
//  UserQuestionCoordinator.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

@Observable
@MainActor
final class UserQuestionCoordinator: UserQuestionResponding {
    // MARK: - Properties

    private(set) var pendingQuestion: UserQuestion?

    @ObservationIgnored
    private var continuation: CheckedContinuation<UserQuestionReply, Error>?

    // MARK: - UserQuestionResponding

    func answer(_ question: UserQuestion) async throws -> UserQuestionReply {
        cancelPending()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                pendingQuestion = question
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                self?.cancelPending(questionId: question.id)
            }
        }
    }

    // MARK: - Input functions

    func submit(text: String, questionId: UUID) {
        let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let question = pendingQuestion, question.id == questionId, !answer.isEmpty else { return }
        let bounded = String(answer.prefix(UserQuestionContent.maximumAnswerLength))
        finish(questionId: questionId, with: .success(.answered(bounded)))
    }

    /// The user skipped the question, so the model continues with its best guess.
    func dismiss(questionId: UUID) {
        finish(questionId: questionId, with: .success(.declined))
    }

    func cancelPending() {
        guard continuation != nil || pendingQuestion != nil else { return }
        finish(questionId: nil, with: .failure(CancellationError()))
    }
}

private extension UserQuestionCoordinator {
    func cancelPending(questionId: UUID) {
        guard pendingQuestion?.id == questionId else { return }
        cancelPending()
    }

    func finish(questionId: UUID?, with result: Result<UserQuestionReply, Error>) {
        if let questionId, pendingQuestion?.id != questionId { return }
        let currentContinuation = continuation
        continuation = nil
        pendingQuestion = nil
        currentContinuation?.resume(with: result)
    }
}

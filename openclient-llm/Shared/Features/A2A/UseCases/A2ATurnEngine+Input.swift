//
//  A2ATurnEngine+Input.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension A2ATurnEngine {
    // MARK: - Input functions

    enum Event {
        case draftChanged(String)
        case sendTapped
        case stopTapped
        case viewAppeared
        case transcriptRetryTapped
        case historyOpened
        case historyRefreshTapped
        case sessionSelected(A2AContextSummary)
        case newChatTapped
        case signedOut
        case regenerateCustomizationTapped
        /// The app came back to the foreground.
        case sceneBecameActive
        /// The app left the foreground.
        case sceneEnteredBackground
        /// The Mac woke from sleep, or a satisfied network path moved to other interfaces. The
        /// scene never moved, yet the chat's stream may have died with the old connection.
        case connectionMayHaveDropped
    }

    /// What the user does with a question the agent asked.
    enum QuestionEvent {
        /// The row of a waiting question asked for the question to be shown.
        case answerTapped
        /// The question sheet was dismissed without an answer; the question remains waiting.
        case dismissed
        /// The user answered the question on screen: the choices picked and what was typed.
        case submitted([String])
        case skipped
    }

    func send(_ event: QuestionEvent) {
        switch event {
        case .answerTapped:
            guard isWaitingForAnswer else { return }
            isQuestionPresented = true
        case .dismissed:
            guard isWaitingForAnswer, isQuestionPresented else { return }
            isQuestionPresented = false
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

}

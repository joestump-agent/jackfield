//
//  KagentQuestionRequest.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentQuestion

/// One question an agent asked with kagent's `ask_user` tool. Its text and its choices are
/// agent-authored content: they are shown as plain text and never acted on.
nonisolated struct KagentQuestion: Equatable, Sendable {
    static let maximumPromptLength = 2_000
    static let maximumChoiceLength = 200
    /// The most choices one question shows. The user can always answer in their own words.
    static let maximumChoices = 20

    let prompt: String
    /// Empty when the user answers in their own words.
    let choices: [String]
    /// Whether the answer may hold more than one choice.
    let allowsMultiple: Bool
}

// MARK: - KagentQuestionRequest

/// The questions a parked turn waits on: kagent's `ask_user_request`, carried by an
/// `input-required` status under the human-in-the-loop extension.
nonisolated struct KagentQuestionRequest: Equatable, Identifiable, Sendable {
    /// The most questions one request may hold. An answer is positional, one entry per question,
    /// so a request that holds more cannot be answered in part and is not offered at all.
    static let maximumQuestions = 10

    /// The request's own id, which the answer repeats.
    let id: String
    /// The task that waits, which the answer is sent to.
    let taskID: String
    let questions: [KagentQuestion]
}

// MARK: - KagentQuestionAnswer

/// What the user did with one question of a request.
nonisolated enum KagentQuestionAnswer: Equatable, Sendable {
    /// The choices the user picked and what they typed, in that order. Never empty.
    case answered([String])
    case skipped

    /// What the agent is told about a question the user skipped. kagent pairs answers with
    /// questions by position, so a skipped question still takes its place. The agent reads it,
    /// so it is not localized.
    static let skippedAnswer = "The user skipped this question. Use your best guess and say which assumption you made."

    /// The entry of kagent's `answers` list for this question.
    var values: [String] {
        switch self {
        case .answered(let values): values
        case .skipped: [Self.skippedAnswer]
        }
    }

    /// The prose sent beside the structured answers, which is what the transcript shows as the
    /// user's message: one line per question.
    static func text(_ answers: [KagentQuestionAnswer]) -> String {
        answers.map { answer in
            switch answer {
            case .answered(let values): values.joined(separator: ", ")
            case .skipped: String(localized: "Skipped")
            }
        }
        .joined(separator: "\n")
    }
}

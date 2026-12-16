//
//  UserQuestion.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - UserQuestionContent

/// The validated question a tool wants to ask, parsed from model-supplied arguments.
nonisolated struct UserQuestionContent: Equatable, Sendable {
    static let maximumPromptLength = 2_000
    static let maximumChoiceLength = 200
    static let maximumChoices = 8
    static let minimumChoices = 2
    static let maximumAnswerLength = 2_000

    let prompt: String
    /// Empty when the user answers in their own words.
    let choices: [String]
    /// Whether the user may type an answer instead of picking a choice.
    let allowsFreeText: Bool
    /// Whether the answer may hold several choices. The built-in `ask_user` tool never asks for
    /// that; a kagent agent's question can.
    var allowsMultipleChoices = false
}

// MARK: - UserQuestion

/// One question waiting for the user's answer.
nonisolated struct UserQuestion: Equatable, Identifiable, Sendable {
    let id: UUID
    let toolCallId: String
    let toolName: String
    let content: UserQuestionContent

    var prompt: String { content.prompt }
    var choices: [String] { content.choices }
    var allowsFreeText: Bool { content.allowsFreeText }
    var allowsMultipleChoices: Bool { content.allowsMultipleChoices }

    /// The question for display: model output shown as plain text without control characters.
    var displayPrompt: String {
        Self.displayText(content.prompt)
    }

    var displayChoices: [String] {
        choices.map(Self.displayText)
    }

    static func displayText(_ value: String) -> String {
        var display = ""
        for scalar in value.unicodeScalars {
            let keepsFormatting = scalar.value == 9 || scalar.value == 10
            if keepsFormatting || !CharacterSet.controlCharacters.contains(scalar) {
                display.unicodeScalars.append(scalar)
            }
        }
        return display
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
    }
}

// MARK: - UserQuestionReply

/// What the user said, or why the model got no answer.
nonisolated enum UserQuestionReply: Equatable, Sendable {
    case answered(String)
    /// The user skipped the question.
    case declined
    /// Nothing can present questions where the tool ran.
    case unavailable
    /// A question was already asked in this response.
    case alreadyAsked
}

// MARK: - UserQuestionAllowance

/// One question per response, shared by every round of a run.
final class UserQuestionAllowance: Sendable {
    private let lock = NSLock()
    private var isConsumed = false

    /// Returns true only for the first call.
    func consume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isConsumed else { return false }
        isConsumed = true
        return true
    }
}

// MARK: - UserQuestionResponding

@MainActor
protocol UserQuestionResponding: Sendable {
    func answer(_ question: UserQuestion) async throws -> UserQuestionReply
}

//
//  AskUserTool.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct AskUserTool: UserQuestionToolProtocol {
    // MARK: - Properties

    static let name = "ask_user"

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: Self.name,
                description: "Ask the user one question when the request is ambiguous or a missing detail " +
                    "would materially change the answer. The response waits for the user. " +
                    "Ask at most one question per response and never for something you can reasonably assume.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "question": ToolParameterProperty(
                            type: "string",
                            description: "The question, in the user's language."
                        ),
                        "choices": ToolParameterProperty(
                            type: "array",
                            description: "2 to 8 short options for the user to pick from. " +
                                "Omit for a free-text answer.",
                            items: ToolParameterProperty(type: "string", description: "One option.")
                        ),
                        "allow_free_text": ToolParameterProperty(
                            type: "boolean",
                            description: "Whether the user may type an answer instead of picking a choice. " +
                                "Defaults to true."
                        )
                    ],
                    required: ["question"]
                )
            )
        )
    }

    // MARK: - Execute

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        return Self.result(for: .unavailable)
    }

    func userQuestion(from arguments: String) throws -> UserQuestionContent {
        guard let data = arguments.data(using: .utf8),
              let json = try? JSONDecoder().decode(Arguments.self, from: data) else {
            throw AskUserToolError.invalidArguments
        }
        let prompt = json.question?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !prompt.isEmpty else { throw AskUserToolError.missingQuestion }
        guard !UserQuestion.displayText(prompt).isEmpty else { throw AskUserToolError.missingQuestion }
        guard prompt.count <= UserQuestionContent.maximumPromptLength else { throw AskUserToolError.questionTooLong }
        let choices = try Self.validatedChoices(json.choices)
        return UserQuestionContent(
            prompt: prompt,
            choices: choices,
            allowsFreeText: json.allowFreeText ?? true
        )
    }

    func execute(arguments: String, reply: UserQuestionReply) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        return Self.result(for: reply)
    }

    // MARK: - Private

    private static func result(for reply: UserQuestionReply) -> ToolExecutionResult {
        switch reply {
        case .answered(let answer):
            let bounded = String(answer.prefix(UserQuestionContent.maximumAnswerLength))
            return ToolExecutionResult(text: String(localized: "The user answered: \"\(bounded)\""))
        case .declined:
            return ToolExecutionResult(text: String(localized: """
                The user skipped the question without answering. Answer with your best guess, \
                say which assumption you made, and do not ask again in this response.
                """))
        case .unavailable:
            return ToolExecutionResult(text: String(localized: """
                The user cannot be asked here. Answer with your best guess and say which assumption you made.
                """))
        case .alreadyAsked:
            return ToolExecutionResult(text: String(localized: """
                Only one question can be asked per response and it has already been asked. \
                Answer with your best guess and say which assumption you made.
                """))
        }
    }

    private static func validatedChoices(_ choices: [String]?) throws -> [String] {
        guard let choices, !choices.isEmpty else { return [] }
        let trimmed = choices.map { UserQuestion.displayText($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard trimmed.count >= UserQuestionContent.minimumChoices,
              trimmed.count <= UserQuestionContent.maximumChoices,
              trimmed.allSatisfy({ !$0.isEmpty }),
              Set(trimmed).count == trimmed.count else {
            throw AskUserToolError.invalidChoices
        }
        guard trimmed.allSatisfy({ $0.count <= UserQuestionContent.maximumChoiceLength }) else {
            throw AskUserToolError.choiceTooLong
        }
        return trimmed
    }
}

// MARK: - Arguments

private struct Arguments: Decodable {
    let question: String?
    let choices: [String]?
    let allowFreeText: Bool?

    enum CodingKeys: String, CodingKey {
        case question, choices
        case allowFreeText = "allow_free_text"
    }
}

// MARK: - AskUserToolError

nonisolated enum AskUserToolError: LocalizedError {
    case invalidArguments
    case missingQuestion
    case questionTooLong
    case invalidChoices
    case choiceTooLong

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            String(localized: "ask_user needs a JSON object with a question string.")
        case .missingQuestion:
            String(localized: "ask_user needs a nonblank question.")
        case .questionTooLong:
            String(localized: """
                The question is too long. Keep it under \(UserQuestionContent.maximumPromptLength) characters.
                """)
        case .invalidChoices:
            String(localized: """
                choices must list 2 to \(UserQuestionContent.maximumChoices) distinct, nonblank options, or be omitted.
                """)
        case .choiceTooLong:
            String(localized: "Each choice must be under \(UserQuestionContent.maximumChoiceLength) characters.")
        }
    }
}

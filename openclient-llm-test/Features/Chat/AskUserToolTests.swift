//
//  AskUserToolTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AskUserToolTests: XCTestCase {
    // MARK: - Tests — definition

    func test_definition_isRegisteredAsAlwaysAllowedBuiltIn() {
        // Given
        let sut = AskUserTool()

        // Then
        XCTAssertEqual(sut.definition.function.name, "ask_user")
        XCTAssertEqual(sut.definition.function.parameters.required, ["question"])
        XCTAssertEqual(BuiltInTool(rawValue: "ask_user"), .askUser)
        XCTAssertEqual(BuiltInTool.askUser.defaultPermission, .alwaysAllow)
        XCTAssertTrue(BuiltInTool.askUser.isEnabledByDefault)
    }

    // MARK: - Tests — userQuestion

    func test_userQuestion_promptOnly_trimsPromptAndAllowsFreeText() throws {
        // Given
        let sut = AskUserTool()

        // When
        let question = try sut.userQuestion(from: #"{"question":"  Which city?  "}"#)

        // Then
        XCTAssertEqual(question, UserQuestionContent(prompt: "Which city?", choices: [], allowsFreeText: true))
    }

    func test_userQuestion_choicesAndFreeTextFlag_trimsChoicesAndKeepsFlag() throws {
        // Given
        let sut = AskUserTool()

        // When
        let question = try sut.userQuestion(
            from: #"{"question":"Which plan?","choices":[" Personal ","Family"],"allow_free_text":false}"#
        )

        // Then
        XCTAssertEqual(
            question,
            UserQuestionContent(prompt: "Which plan?", choices: ["Personal", "Family"], allowsFreeText: false)
        )
    }

    func test_userQuestion_blankPrompt_throwsMissingQuestion() {
        // Given
        let sut = AskUserTool()

        // When
        XCTAssertThrowsError(try sut.userQuestion(from: #"{"question":"   "}"#)) { error in
            // Then
            XCTAssertEqual(error as? AskUserToolError, .missingQuestion)
        }
    }

    func test_userQuestion_promptMadeOnlyOfControlCharacters_throwsMissingQuestion() {
        // Given
        let sut = AskUserTool()

        // When / Then
        XCTAssertThrowsError(try sut.userQuestion(from: "{\"question\":\"\\u{200B}\\u{0001}\"}")) { error in
            XCTAssertEqual(error as? AskUserToolError, .missingQuestion)
        }
    }

    func test_userQuestion_malformedJSON_throwsInvalidArguments() {
        // Given
        let sut = AskUserTool()

        // When
        XCTAssertThrowsError(
            try sut.userQuestion(from: #"{"question":"A","choices":"Yes"}"#)
        ) { error in
            // Then
            XCTAssertEqual(error as? AskUserToolError, .invalidArguments)
        }
    }

    func test_userQuestion_duplicateOrSingleChoice_throwsInvalidChoices() {
        // Given
        let sut = AskUserTool()

        // Then
        XCTAssertThrowsError(try sut.userQuestion(from: #"{"question":"A","choices":["Yes"," Yes "]}"#)) { error in
            XCTAssertEqual(error as? AskUserToolError, .invalidChoices)
        }
        XCTAssertThrowsError(try sut.userQuestion(from: #"{"question":"A","choices":["Yes"]}"#)) { error in
            XCTAssertEqual(error as? AskUserToolError, .invalidChoices)
        }
    }

    func test_userQuestion_choicesThatDifferOnlyByControlCharacters_throwInvalidChoices() {
        // Given
        let sut = AskUserTool()

        // When / Then
        XCTAssertThrowsError(
            try sut.userQuestion(from: "{\"question\":\"A\",\"choices\":[\"Yes\",\"Yes\\u{200B}\"]}")
        ) { error in
            XCTAssertEqual(error as? AskUserToolError, .invalidChoices)
        }
    }

    func test_userQuestion_overlongPromptOrChoice_throwsLengthErrors() {
        // Given
        let sut = AskUserTool()
        let longPrompt = String(repeating: "a", count: UserQuestionContent.maximumPromptLength + 1)
        let longChoice = String(repeating: "b", count: UserQuestionContent.maximumChoiceLength + 1)

        // Then
        XCTAssertThrowsError(try sut.userQuestion(from: #"{"question":"\#(longPrompt)"}"#)) { error in
            XCTAssertEqual(error as? AskUserToolError, .questionTooLong)
        }
        XCTAssertThrowsError(
            try sut.userQuestion(
                from: #"{"question":"A","choices":["\#(longChoice)","No"]}"#
            )
        ) { error in
            XCTAssertEqual(error as? AskUserToolError, .choiceTooLong)
        }
    }

    func test_displayPrompt_removesControlCharactersAndBlankLines() {
        // Given
        let question = UserQuestion(
            id: UUID(),
            toolCallId: "call-1",
            toolName: AskUserTool.name,
            content: UserQuestionContent(
                prompt: "Line one\u{202E}\n \nLine two\u{07}",
                choices: [],
                allowsFreeText: true
            )
        )

        // Then
        XCTAssertEqual(question.displayPrompt, "Line one\n\nLine two")
    }

    // MARK: - Tests — execute

    func test_execute_withoutReply_returnsUnavailableResult() async throws {
        // Given
        let sut = AskUserTool()

        // When
        let result = try await sut.execute(arguments: #"{"question":"Which city?"}"#)

        // Then
        XCTAssertEqual(
            result.text,
            String(localized: """
                The user cannot be asked here. Answer with your best guess and say which assumption you made.
                """)
        )
    }

    func test_execute_answered_returnsQuotedAndBoundedAnswer() async throws {
        // Given
        let sut = AskUserTool()
        let answer = String(repeating: "x", count: UserQuestionContent.maximumAnswerLength + 50)

        // When
        let result = try await sut.execute(
            arguments: #"{"question":"Which city?"}"#,
            reply: .answered(answer)
        )

        // Then
        let bounded = String(answer.prefix(UserQuestionContent.maximumAnswerLength))
        XCTAssertEqual(result.text, "The user answered: \"\(bounded)\"")
    }

    func test_execute_declinedUnavailableOrAlreadyAsked_tellsModelToGuess() async throws {
        // Given
        let sut = AskUserTool()

        // Then
        for reply in [UserQuestionReply.declined, .unavailable, .alreadyAsked] {
            let result = try await sut.execute(arguments: #"{"question":"Which city?"}"#, reply: reply)
            XCTAssertTrue(result.text.contains("best guess"), "Expected \(reply) to tell the model to guess")
        }
        let declined = try await sut.execute(arguments: #"{"question":"Which city?"}"#, reply: .declined)
        XCTAssertTrue(declined.text.contains("skipped"))
        let unavailable = try await sut.execute(arguments: #"{"question":"Which city?"}"#, reply: .unavailable)
        XCTAssertTrue(unavailable.text.contains("cannot be asked"))
        let alreadyAsked = try await sut.execute(arguments: #"{"question":"Which city?"}"#, reply: .alreadyAsked)
        XCTAssertTrue(alreadyAsked.text.contains("already been asked"))
    }
}

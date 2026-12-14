//
//  UserQuestionCoordinatorTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class UserQuestionCoordinatorTests: XCTestCase {
    // MARK: - Tests

    func test_answer_pendsQuestionUntilSubmitted() async throws {
        // Given
        let sut = UserQuestionCoordinator()
        let question = makeQuestion()

        // When
        let task = Task { try await sut.answer(question) }
        let pending = try await waitForPendingQuestion(in: sut)

        // Then
        XCTAssertEqual(pending, question)

        // When
        sut.submit(text: " Paris ", questionId: question.id)

        // Then
        let reply = try await task.value
        XCTAssertEqual(reply, .answered("Paris"))
        XCTAssertNil(sut.pendingQuestion)
    }

    func test_submit_blankTextOrStaleQuestionId_keepsQuestionPending() async throws {
        // Given
        let sut = UserQuestionCoordinator()
        let question = makeQuestion()
        let task = Task { try await sut.answer(question) }
        _ = try await waitForPendingQuestion(in: sut)

        // When
        sut.submit(text: "   ", questionId: question.id)
        sut.submit(text: "Paris", questionId: UUID())

        // Then
        XCTAssertEqual(sut.pendingQuestion, question)

        // Cleanup
        sut.dismiss(questionId: question.id)
        let reply = try await task.value
        XCTAssertEqual(reply, .declined)
    }

    func test_submit_overlongAnswer_boundsReply() async throws {
        // Given
        let sut = UserQuestionCoordinator()
        let question = makeQuestion()
        let task = Task { try await sut.answer(question) }
        _ = try await waitForPendingQuestion(in: sut)
        let answer = String(repeating: "x", count: UserQuestionContent.maximumAnswerLength + 10)

        // When
        sut.submit(text: answer, questionId: question.id)

        // Then
        let expected = String(answer.prefix(UserQuestionContent.maximumAnswerLength))
        let reply = try await task.value
        XCTAssertEqual(reply, .answered(expected))
    }

    func test_dismiss_resumesWithDeclined() async throws {
        // Given
        let sut = UserQuestionCoordinator()
        let question = makeQuestion()
        let task = Task { try await sut.answer(question) }
        _ = try await waitForPendingQuestion(in: sut)

        // When
        sut.dismiss(questionId: question.id)

        // Then
        let reply = try await task.value
        XCTAssertEqual(reply, .declined)
        XCTAssertNil(sut.pendingQuestion)
    }

    func test_cancelPending_resumesWithCancellation() async throws {
        // Given
        let sut = UserQuestionCoordinator()
        let task = Task { try await sut.answer(makeQuestion()) }
        _ = try await waitForPendingQuestion(in: sut)

        // When
        sut.cancelPending()

        // Then
        await assertCancelled(task)
        XCTAssertNil(sut.pendingQuestion)
    }

    func test_answer_cancelledTask_clearsPendingQuestion() async throws {
        // Given
        let sut = UserQuestionCoordinator()
        let task = Task { try await sut.answer(makeQuestion()) }
        _ = try await waitForPendingQuestion(in: sut)

        // When
        task.cancel()

        // Then
        await assertCancelled(task)
        for _ in 0..<20 {
            if sut.pendingQuestion == nil { break }
            await Task.yield()
        }
        XCTAssertNil(sut.pendingQuestion)
    }
}

private extension UserQuestionCoordinatorTests {
    func makeQuestion() -> UserQuestion {
        UserQuestion(
            id: UUID(),
            toolCallId: "call-1",
            toolName: AskUserTool.name,
            content: UserQuestionContent(prompt: "Which city?", choices: [], allowsFreeText: true)
        )
    }

    func waitForPendingQuestion(in coordinator: UserQuestionCoordinator) async throws -> UserQuestion {
        for _ in 0..<100 {
            if let question = coordinator.pendingQuestion { return question }
            await Task.yield()
        }
        XCTFail("Expected a pending user question")
        throw CoordinatorTestError.questionNotPresented
    }

    func assertCancelled(_ task: Task<UserQuestionReply, Error>) async {
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }
}

private enum CoordinatorTestError: Error {
    case questionNotPresented
}

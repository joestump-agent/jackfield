//
//  ChatSystemPromptEditorViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatSystemPromptEditorViewModelTests: XCTestCase {
    // MARK: - Properties

    private var saved: [String] = []

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        saved = []
    }

    // MARK: - Tests

    func test_send_textChanged_typingALongPrompt_savesOnceAfterThePause() async throws {
        // Given
        let prompt = String(repeating: "Answer briefly. ", count: 20)
        let sut = makeSUT(saveDelay: .milliseconds(20))

        // When
        for end in prompt.indices { sut.send(.textChanged(String(prompt[...end]))) }
        XCTAssertEqual(saved, [], "Nothing is saved while the typing goes on.")
        for _ in 0..<200 where saved.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(60))

        // Then
        XCTAssertEqual(saved, [prompt])
    }

    func test_send_editingEnded_savesTheLastTextAtOnce_andOnlyOnce() {
        // Given
        let sut = makeSUT()
        sut.send(.textChanged("You are a pirate"))

        // When
        sut.send(.editingEnded)
        sut.send(.editingEnded)

        // Then
        XCTAssertEqual(saved, ["You are a pirate"])
    }

    func test_send_editingEnded_withoutAnEdit_savesNothing() {
        // Given
        let sut = makeSUT(text: "Original")
        sut.send(.textChanged("Original!"))
        sut.send(.textChanged("Original"))

        // When
        sut.send(.editingEnded)

        // Then
        XCTAssertEqual(saved, [])
    }

    func test_send_textChanged_afterEditingEndedAndRelease_isStillSaved() async throws {
        // Given: the keyboard commits a correction after the sheet closed and let go of the editor.
        var sut: ChatSystemPromptEditorViewModel? = makeSUT(saveDelay: .milliseconds(20))
        sut?.send(.editingEnded)

        // When
        sut?.send(.textChanged("Corrected"))
        sut = nil
        for _ in 0..<200 where saved.isEmpty { try await Task.sleep(for: .milliseconds(10)) }

        // Then
        XCTAssertEqual(saved, ["Corrected"])
    }

    func test_send_templateSelected_replacesTheTextAndSavesAtOnce() {
        // Given
        let sut = makeSUT(text: "Original")
        sut.send(.textChanged("Original, edited"))

        // When
        sut.send(.templateSelected("Template"))

        // Then
        XCTAssertEqual(sut.text, "Template")
        XCTAssertEqual(saved, ["Template"])
    }

    func test_send_chatPromptChanged_withoutAnEdit_showsTheNewPrompt() {
        // Given
        let sut = makeSUT(text: "Original")

        // When
        sut.send(.chatPromptChanged("From another device"))
        sut.send(.editingEnded)

        // Then
        XCTAssertEqual(sut.text, "From another device")
        XCTAssertEqual(saved, [])
    }

    func test_send_chatPromptChanged_duringAnEdit_keepsTheEdit() {
        // Given
        let sut = makeSUT(text: "Original")
        sut.send(.textChanged("Original, edited"))

        // When
        sut.send(.chatPromptChanged("From another device"))
        sut.send(.editingEnded)

        // Then
        XCTAssertEqual(saved, ["Original, edited"])
    }

    func test_send_chatPromptChanged_echoOfASave_doesNotUndoNewerTyping() {
        // Given
        let sut = makeSUT(text: "Original")
        sut.send(.textChanged("First"))
        sut.send(.editingEnded)
        sut.send(.textChanged("First, and more"))

        // When
        sut.send(.chatPromptChanged("First"))

        // Then
        XCTAssertEqual(sut.text, "First, and more")
    }
}

// MARK: - Private

private extension ChatSystemPromptEditorViewModelTests {
    func makeSUT(text: String = "", saveDelay: Duration = .seconds(600)) -> ChatSystemPromptEditorViewModel {
        ChatSystemPromptEditorViewModel(text: text, saveDelay: saveDelay) { [weak self] in self?.saved.append($0) }
    }
}

//
//  MessageBubbleViewRowTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class MessageBubbleViewRowTests: XCTestCase {
    func test_streamingThinkingOnly_keepsWaitingStateInMessageRow() {
        // Given
        let message = ChatMessage(role: .assistant, content: "", reasoningContent: "Checking the forecast")

        // When
        let sut = MessageBubbleView(message: message, isStreaming: true)

        // Then
        XCTAssertTrue(sut.showsAssistantRow)
        XCTAssertTrue(sut.showsThinkingIndicator)
    }

    func test_streamingAnswer_hidesWaitingState() {
        // Given
        let message = ChatMessage(role: .assistant, content: "Here", reasoningContent: "Checking the forecast")

        // When
        let sut = MessageBubbleView(message: message, isStreaming: true)

        // Then
        XCTAssertTrue(sut.showsAssistantRow)
        XCTAssertFalse(sut.showsThinkingIndicator)
    }

    func test_finishedThinkingOnly_hidesEmptyMessageRow() {
        // Given
        let message = ChatMessage(role: .assistant, content: "", reasoningContent: "Checking the forecast")

        // When
        let sut = MessageBubbleView(message: message)

        // Then
        XCTAssertFalse(sut.showsAssistantRow)
        XCTAssertFalse(sut.showsThinkingIndicator)
    }

    func test_interruptedThinkingOnly_keepsMessageRowForRetry() {
        // Given
        let message = ChatMessage(
            role: .assistant,
            content: "",
            reasoningContent: "Checking the forecast",
            responseInterruption: .backgroundTaskEnded
        )

        // When
        let sut = MessageBubbleView(message: message)

        // Then
        XCTAssertTrue(sut.showsAssistantRow)
    }
}

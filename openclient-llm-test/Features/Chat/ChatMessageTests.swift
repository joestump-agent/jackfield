//
//  ChatMessageTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 26/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatMessageTests: XCTestCase {
    func test_codable_imageGenerationAttempt_roundTripsOptionalValues() throws {
        // Given
        let attempts: [Bool?] = [nil, false, true]
        for attempted in attempts {
            let message = ChatMessage(role: .user, content: "Draw a cat", imageGenerationAttempted: attempted)

            // When
            let data = try JSONEncoder().encode(message)
            let restored = try JSONDecoder().decode(ChatMessage.self, from: data)

            // Then
            XCTAssertEqual(restored, message)
            XCTAssertEqual(restored.imageGenerationAttempted, attempted)
            if attempted == nil {
                let text = try XCTUnwrap(String(data: data, encoding: .utf8))
                XCTAssertFalse(text.contains("imageGenerationAttempted"))
            }
        }
    }

    func test_decode_legacyMessageWithoutImageGenerationAttempt_defaultsToNil() throws {
        // Given
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","role":"user","content":"Draw a cat","timestamp":0}
        """

        // When
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))

        // Then
        XCTAssertNil(message.imageGenerationAttempted)
    }

    func test_tokenUsage_decodesLegacyValueWithoutGenerationTime() throws {
        // Given
        let json = """
        {"promptTokens":12,"completionTokens":34,"totalTokens":46}
        """

        // When
        let usage = try JSONDecoder().decode(TokenUsage.self, from: Data(json.utf8))

        // Then
        XCTAssertEqual(usage, TokenUsage(promptTokens: 12, completionTokens: 34, totalTokens: 46))
        XCTAssertNil(usage.generationSeconds)
        XCTAssertNil(usage.tokensPerSecond)
    }

    func test_tokenUsage_encodesGenerationTimeOnlyWhenMeasured() throws {
        // Given
        let usage = TokenUsage(completionTokens: 40, totalTokens: 40, generationSeconds: 2)

        // When
        let data = try JSONEncoder().encode(usage)
        let restored = try JSONDecoder().decode(TokenUsage.self, from: data)
        let unmeasured = try JSONEncoder().encode(TokenUsage(totalTokens: 1))

        // Then
        XCTAssertEqual(restored, usage)
        XCTAssertEqual(restored.tokensPerSecond ?? 0, 20, accuracy: 0.001)
        XCTAssertNotNil(String(data: data, encoding: .utf8)?.range(of: "generationSeconds"))
        XCTAssertNil(String(data: unmeasured, encoding: .utf8)?.range(of: "generationSeconds"))
    }

    func test_tokensPerSecond_requiresCompletionTokensAndMeasuredTime() {
        // Given
        let cases: [(TokenUsage, Double?)] = [
            (TokenUsage(), nil),
            (TokenUsage(completionTokens: 10), nil),
            (TokenUsage(completionTokens: 10, generationSeconds: 0), nil),
            (TokenUsage(completionTokens: 0, generationSeconds: 1), nil),
            (TokenUsage(completionTokens: 110, generationSeconds: 1), 110)
        ]

        // Then
        for (usage, expected) in cases {
            XCTAssertEqual(usage.tokensPerSecond, expected)
        }
    }

    func test_generationTimer_measuresFromFirstStartOnly() throws {
        // Given
        var timer = GenerationTimer()
        XCTAssertNil(timer.elapsedSeconds())

        // When
        timer.start()
        let startedAt = try XCTUnwrap(timer.startedAt)
        timer.start()

        // Then
        XCTAssertEqual(timer.startedAt, startedAt)
        let elapsed = try XCTUnwrap(timer.elapsedSeconds())
        XCTAssertGreaterThanOrEqual(elapsed, 0)
    }

    func test_hasSameRequestContent_onlyImageGenerationAttemptChanges_returnsTrue() {
        // Given
        let original = ChatMessage(role: .user, content: "Draw a cat")
        var reserved = original
        reserved.imageGenerationAttempted = true

        // When
        let result = reserved.hasSameRequestContent(as: original)

        // Then
        XCTAssertTrue(result)
        XCTAssertNotEqual(reserved, original)
    }

    func test_hasSameRequestContent_withNormalizedAttachment_returnsTrue() {
        // Given
        let messageId = UUID()
        let attachmentId = UUID()
        let transient = ChatMessage(
            id: messageId,
            role: .user,
            content: "Review this",
            attachments: [.init(
                id: attachmentId,
                type: .pdf,
                fileName: "document.pdf",
                mimeType: "application/pdf",
                fileRelativePath: "",
                transientData: Data("PDF".utf8)
            )]
        )
        let persisted = ChatMessage(
            id: messageId,
            role: .user,
            content: "Review this",
            attachments: [.init(
                id: attachmentId,
                type: .pdf,
                fileName: "document.pdf",
                mimeType: "application/pdf",
                fileRelativePath: "Attachments/conversation/document.pdf"
            )]
        )

        // When
        let result = transient.hasSameRequestContent(as: persisted)

        // Then
        XCTAssertTrue(result)
    }

    func test_codable_isEphemeralToolResult_roundTripsOptionalValues() throws {
        // Given
        let flags: [Bool?] = [nil, false, true]
        for flagged in flags {
            let message = ChatMessage(
                role: .tool, content: "47.606200, -122.332100", toolCallId: "call-1",
                toolName: "get_location", isEphemeralToolResult: flagged
            )

            // When
            let data = try JSONEncoder().encode(message)
            let restored = try JSONDecoder().decode(ChatMessage.self, from: data)

            // Then
            XCTAssertEqual(restored, message)
            XCTAssertEqual(restored.isEphemeralToolResult, flagged)
            if flagged == nil {
                let text = try XCTUnwrap(String(data: data, encoding: .utf8))
                XCTAssertFalse(text.contains("isEphemeralToolResult"))
            }
        }
    }

    func test_decode_legacyMessageWithoutIsEphemeralToolResult_defaultsToNil() throws {
        // Given
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","role":"tool","content":"10:00","timestamp":0}
        """

        // When
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))

        // Then
        XCTAssertNil(message.isEphemeralToolResult)
    }

    func test_maskingEphemeralResults_replacesFlaggedContentWithPlaceholder() {
        // Given
        let ephemeral = ChatMessage(
            role: .tool, content: "47.606200, -122.332100", toolCallId: "call-1",
            toolName: "get_location", isEphemeralToolResult: true
        )
        let regular = ChatMessage(
            role: .tool, content: "10:00", toolCallId: "call-2", toolName: "get_current_datetime"
        )
        let unflagged = ChatMessage(
            role: .tool, content: "raw", toolCallId: "call-3", toolName: "mcp_tool",
            isEphemeralToolResult: false
        )

        // When
        let masked = ChatMessage.maskingEphemeralResults(in: [ephemeral, regular, unflagged])

        // Then
        XCTAssertEqual(masked[0].content, ChatMessage.ephemeralResultPlaceholder)
        XCTAssertEqual(masked[0].id, ephemeral.id)
        XCTAssertEqual(masked[0].toolName, "get_location")
        XCTAssertEqual(masked[1].content, "10:00")
        XCTAssertEqual(masked[2].content, "raw")
    }

    func test_maskingEphemeralResults_alreadyMasked_staysStable() {
        // Given
        let message = ChatMessage(
            role: .tool, content: ChatMessage.ephemeralResultPlaceholder, toolCallId: "call-1",
            toolName: "get_location", isEphemeralToolResult: true
        )

        // When
        let masked = ChatMessage.maskingEphemeralResults(in: [message])

        // Then
        XCTAssertEqual(masked, [message])
    }
}

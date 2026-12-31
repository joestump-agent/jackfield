//
//  AgentStreamUseCaseMaskingTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentStreamUseCaseMaskingTests: XCTestCase {
    func test_maskOldToolResults_toolsWithEffects_neverAskForAnotherCall() throws {
        for name in ["save_memory", "generate_image", "bash", "write", "edit", "cron_create", "mcp_mail_send"] {
            // When
            let stub = try maskedFirstResult(toolName: name, content: String(repeating: "x", count: 2_000))

            // Then
            XCTAssertTrue(stub.hasPrefix("[Tool result from \(name) elided;"), name)
            XCTAssertTrue(stub.contains("do not repeat it"), name)
            XCTAssertFalse(stub.contains("call \(name) again"), name)
        }
    }

    func test_maskOldToolResults_readOnlyTools_canBeCalledAgain() throws {
        for name in ["read", "grep", "web_search", "get_conversation", MCPToolSearchTool.name] {
            // When
            let stub = try maskedFirstResult(toolName: name, content: String(repeating: "x", count: 2_000))

            // Then
            XCTAssertTrue(stub.contains("call \(name) again with {\"round\":0} to recover"), name)
        }
    }

    func test_maskOldToolResults_shortResult_staysVerbatim() throws {
        let content = "Scheduled task 42"

        XCTAssertEqual(try maskedFirstResult(toolName: "cron_create", content: content), content)
    }

    func test_maskOldToolResults_reusedCallID_echoesTheArgumentsOfItsOwnRound() {
        // Given
        let messages = (0..<6).flatMap {
            makeRound($0, callID: "call_0", toolName: "read", content: String(repeating: "x", count: 2_000))
        }

        // When
        let stubs = makeSut().maskOldToolResults(in: messages).filter { $0.role == .tool }.prefix(2)

        // Then
        XCTAssertTrue(stubs[0].content.contains("{\"round\":0}"))
        XCTAssertTrue(stubs[1].content.contains("{\"round\":1}"))
    }
}

// MARK: - Helpers

private extension AgentStreamUseCaseMaskingTests {
    func makeSut() -> AgentStreamUseCase {
        AgentStreamUseCase(repository: MockChatRepository())
    }

    func maskedFirstResult(toolName: String, content: String) throws -> String {
        let messages = (0..<5).flatMap { makeRound($0, callID: "call_\($0)", toolName: toolName, content: content) }
        return try XCTUnwrap(makeSut().maskOldToolResults(in: messages).first { $0.role == .tool }).content
    }

    func makeRound(_ round: Int, callID: String, toolName: String, content: String) -> [ChatMessage] {
        let call = ToolCall(
            id: callID, type: "function", function: ToolCallFunction(name: toolName, arguments: "{\"round\":\(round)}")
        )
        return [
            ChatMessage(role: .assistant, content: "", toolCalls: [call]),
            ChatMessage(role: .tool, content: content, toolCallId: callID, toolName: toolName)
        ]
    }
}

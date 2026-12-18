//
//  KagentChatDisplayItemTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KagentChatDisplayItemTests: XCTestCase {
    func test_items_consecutiveToolRows_foldIntoOneGroupNamedAfterTheFirst() {
        // Given
        let blocks: [KagentChatBlock] = [
            .userMessage(id: "u", text: "Check it", sentAt: Date()),
            tool("t1"), tool("t2"), tool("t3"),
            .agentText(id: "a", text: "Done", isStreaming: false)
        ]

        // When
        let items = KagentChatDisplayItem.items(for: blocks)

        // Then
        XCTAssertEqual(items.map(\.id), ["u", "t1", "a"])
        guard case .toolGroup(_, let rows) = items[1] else {
            return XCTFail("Expected a tool group, got \(items[1])")
        }
        XCTAssertEqual(rows.map(\.id), ["t1", "t2", "t3"])
    }

    func test_items_singleToolRow_staysABlock() {
        // Given
        let blocks: [KagentChatBlock] = [tool("t1"), .agentText(id: "a", text: "Done", isStreaming: false), tool("t2")]

        // When
        let items = KagentChatDisplayItem.items(for: blocks)

        // Then
        XCTAssertEqual(items, blocks.map(KagentChatDisplayItem.block))
    }

    func test_items_textBetweenToolRows_startsANewGroup() {
        // Given
        let blocks: [KagentChatBlock] = [
            tool("t1"), tool("t2"),
            .agentText(id: "a", text: "Halfway", isStreaming: false),
            tool("t3"), tool("t4")
        ]

        // When
        let items = KagentChatDisplayItem.items(for: blocks)

        // Then
        XCTAssertEqual(items.map(\.id), ["t1", "a", "t3"])
    }

    func test_items_callJoiningARun_keepsTheGroupID() {
        // Given
        let before = KagentChatDisplayItem.items(for: [tool("t1"), tool("t2")])

        // When
        let after = KagentChatDisplayItem.items(for: [tool("t1"), tool("t2"), tool("t3")])

        // Then
        XCTAssertEqual(before.map(\.id), ["t1"])
        XCTAssertEqual(after.map(\.id), ["t1"])
    }

    // MARK: - Private

    private func tool(_ id: String) -> KagentChatBlock {
        .tool(KagentChatToolRow(
            id: id,
            activity: KagentToolActivity(
                id: id, callID: "call-\(id)", name: "Bash", arguments: #"{"command":"ls"}"#, response: nil
            )
        ))
    }
}

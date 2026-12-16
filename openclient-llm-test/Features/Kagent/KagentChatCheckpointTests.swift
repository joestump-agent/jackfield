//
//  KagentChatCheckpointTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// How an agent reply that closes with a harness's `<compaction_info>` block is recognized as a
/// context checkpoint, and how ordinary replies that merely mention such a tag are left alone.
final class KagentChatCheckpointTests: XCTestCase {
    // MARK: - Properties

    /// The block a Crush harness writes after its compaction summary, as a kagent session returned it.
    private let block = """
        <compaction_info replaced_messages="72" replaced_tokens="119263" kept_messages="56" \
        kept_tokens="290957" transcript_path="/data/crush/project/compaction/6e0d2d33/1797451688.txt">
        This checkpoint replaces 72 earlier messages (~119263 tokens).
        The 56 most recent messages (~290957 tokens) were not summarized and follow verbatim.
        Full text of the replaced region: /data/crush/project/compaction/6e0d2d33/1797451688.txt
        When you need an exact quote, error message, or file body from before this checkpoint, read that file \
        instead of guessing at it.
        </compaction_info>
        """

    private let summary = """
        ## Key insights and gotchas
        - Crush names MCP servers from the **first DNS label of the URL host**.
        - Substrate replaces a header that is *present*; it never adds one
        """

    // MARK: - Recognized

    func test_init_replyEndingInCompactionInfo_isACheckpointWithTheSummaryAndCount() throws {
        // Given
        let usage = TokenUsage(promptTokens: 10, completionTokens: 2, totalTokens: 12)
        let sentAt = Date(timeIntervalSince1970: 1_797_451_688)

        // When
        let checkpoint = try XCTUnwrap(KagentChatCheckpoint(
            id: "artifact", text: summary + "\n\n" + block + "\n", sentAt: sentAt, usage: usage
        ))

        // Then: the block, its path, and its prose for the model are gone from what the reader sees.
        XCTAssertEqual(checkpoint.id, "artifact")
        XCTAssertEqual(checkpoint.summary, summary)
        XCTAssertEqual(checkpoint.replacedMessageCount, 72)
        XCTAssertEqual(checkpoint.sentAt, sentAt)
        XCTAssertEqual(checkpoint.usage, usage)
    }

    func test_init_blockWithoutACount_isACheckpointWithoutOne() throws {
        // Given: a bare tag, and one whose count is not a positive number.
        let bare = "Summary\n<compaction_info>\nfor the model\n</compaction_info>"
        let unreadable = "Summary\n  <compaction_info replaced_messages=\"many\">x</compaction_info>"

        // When
        let first = try XCTUnwrap(KagentChatCheckpoint(id: "a", text: bare))
        let second = try XCTUnwrap(KagentChatCheckpoint(id: "b", text: unreadable))

        // Then
        XCTAssertEqual(first.summary, "Summary")
        XCTAssertNil(first.replacedMessageCount)
        XCTAssertEqual(second.summary, "Summary")
        XCTAssertNil(second.replacedMessageCount)
    }

    // MARK: - Not recognized

    func test_init_replyThatOnlyMentionsTheTag_isNotACheckpoint() {
        // Given: the tag inside a sentence, inside a code fence, under another name, and one whose
        // end has not streamed in yet.
        let texts = [
            "Crush closes its summary with <compaction_info>…</compaction_info> for the model.",
            "Here is the format:\n\n```xml\n" + block + "\n```\n",
            "~~~\n" + block + "\n~~~",
            "<compaction_information>x</compaction_information>",
            summary + "\n\n<compaction_info replaced_messages=\"72\">\nThis checkpoint replaces",
            summary
        ]

        // When
        let checkpoints = texts.map { KagentChatCheckpoint(id: "a", text: $0) }

        // Then
        XCTAssertEqual(checkpoints.compactMap { $0 }.count, 0)
    }

    func test_init_blockAfterAClosedCodeFence_isACheckpoint() throws {
        // Given: a summary that quotes code before the harness's block.
        let text = "Ran:\n```sh\nmake test\n```\n" + block

        // When
        let checkpoint = try XCTUnwrap(KagentChatCheckpoint(id: "a", text: text))

        // Then
        XCTAssertEqual(checkpoint.summary, "Ran:\n```sh\nmake test\n```")
    }

    // MARK: - Other markers

    func test_extract_onlyTheNamedTag_isRecognized() {
        // Given: a reply with an unknown tag-shaped block.
        let text = "<thinking>\nkeep me\n</thinking>\nReply"

        // When / Then: an unknown tag is the agent's own text and stays.
        XCTAssertNil(KagentHarnessMarker.extract(KagentChatCheckpoint.tag, from: text))
        XCTAssertEqual(
            KagentHarnessMarker.extract("thinking", from: text),
            KagentHarnessMarker(attributes: [:], remainder: "Reply")
        )
    }
}

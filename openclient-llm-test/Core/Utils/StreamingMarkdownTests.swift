//
//  StreamingMarkdownTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import XCTest
@testable import openclient_llm

@MainActor
final class StreamingMarkdownTests: XCTestCase {
    private let replies = [
        "One\n\nTwo **bold**\n\nThree",
        "# Title\n\nText\nmore text\n\n## Next\nRight below\n\n\n\nFar below\n\n---\n\nEnd",
        "Intro:\n- one\n- **two**\n\n- three\n\n1. a\n2. b\n\nText\n- list\n\n",
        "Before\n```swift\nlet a = 1\n\nlet b = [^x]\n```\nAfter\n\n```\nopen\n\nfence",
        "| a | b |\n|---|---|\n| 1 | 2 |\n\nText | with | pipes\n\n# Head | er\n\n> quote\n> more\n\n>\n\nEnd",
        "- [ ] open\n- [x] done\n\n![alt](https://example.com/a.png)\n\n   \n\t\nÜmläut 🙂 *across\n\nparagraphs*",
        "# A\n\nText[^1]\n\nMore\n\n[^1]: Note\n\nEnd",
        "# A\r\n\r\nText\r\n\r\nEnd",
        "```\ncode\n```",
        "\n\n# Late start\n\nText"
    ]

    // MARK: - Tests — Result

    func test_finish_isWhatTheWholeReplyRendersTo() {
        var finishedCount = 0
        for reply in replies {
            // Given: the reply arrives one character at a time.
            let sut = StreamingMarkdown()
            for prefix in prefixes(of: reply) { _ = sut.update(with: prefix) }

            // When
            let finished = sut.finish(with: reply)

            // Then
            let whole = MarkdownParser.render(reply)
            guard let finished else { continue }
            XCTAssertEqual(finished, whole, reply)
            finishedCount += 1
        }
        XCTAssertEqual(finishedCount, 6, "The others have a footnote, other line ends, or no block to reuse.")
    }

    func test_update_finishedBlocks_areWhatTheirTextRendersTo_andNothingIsLost() {
        for reply in replies {
            let sut = StreamingMarkdown()
            for prefix in prefixes(of: reply) {
                let content = sut.update(with: prefix)
                let finished = content.finished
                XCTAssertEqual(finished, finished.source.isEmpty ? .empty : MarkdownParser.render(finished.source))
                let separator = finished.source.isEmpty || content.tail.isEmpty ? "" : "\n"
                XCTAssertTrue(prefix.hasPrefix(finished.source + separator + content.tail), prefix)
                XCTAssertTrue(
                    prefix.dropFirst((finished.source + separator + content.tail).count).allSatisfy(\.isNewline), prefix
                )
            }
        }
    }

    // MARK: - Tests — Boundaries

    func test_update_unfinishedBlock_staysInTheTail() {
        for block in ["```swift\nlet a = 1\n\nlet b = 2\n", "| a |\n|---|\n| 1 |\n", "- one\n- two\n", "Text\nmore"] {
            let sut = StreamingMarkdown()
            let content = sut.update(with: "# Title\n\n" + block)
            XCTAssertEqual(content.finished.blocks, [.heading(text: "Title", level: 1)], block)
            XCTAssertEqual(content.tail, "\n" + block)
        }
    }

    func test_update_blockThatEnds_isFinished() {
        XCTAssertEqual(finishedBlocks("```\ncode\n```"), [.codeBlock(code: "code", language: nil)])
        XCTAssertEqual(finishedBlocks("| a |\n|---|\n| 1 |\n\n"), [.table(headers: ["a"], rows: [["1"]])])
        XCTAssertEqual(finishedBlocks("- one\n\n"), [.unorderedList(items: [.init(content: "one", depth: 0)])])
        XCTAssertEqual(finishedBlocks("Text\n\nmore"), [.text("Text")])
    }

    func test_update_fromTheFirstFootnoteOn_nothingIsFinished() {
        // Given
        let sut = StreamingMarkdown()
        let reply = "# A\n\nText[^1]\n\nMore\n\nEnd"

        // When
        let content = sut.update(with: reply)

        // Then
        XCTAssertEqual(content.finished.source, "# A")
        XCTAssertNil(sut.finish(with: reply), "Its footnotes are numbered as a whole.")
    }

    func test_update_otherText_startsOver() {
        // Given
        let sut = StreamingMarkdown()
        _ = sut.update(with: "# A\n\nText\n\nMore")

        // When / Then
        XCTAssertNil(sut.finish(with: "# B\n\nText"))
        XCTAssertEqual(sut.update(with: "# B\n\nText").finished.blocks, [.heading(text: "B", level: 1)])
        XCTAssertEqual(sut.update(with: "").tail, "")
    }

    // MARK: - Tests — Work

    func test_update_rendersNothingAgain_whileTheTailGrows() {
        // Given
        let sut = StreamingMarkdown()
        let recorder = WorkCounter.Recorder()
        let sections = (0..<50).map { "## Section \($0)\n\n- one\n- two\n\n```\ncode\n```\n" }.joined()
        _ = sut.update(with: sections)

        WorkCounter.$recorder.withValue(recorder) {
            // When
            var reply = sections
            for _ in 0..<100 {
                reply += "another word "
                _ = sut.update(with: reply)
            }

            // Then
            XCTAssertEqual(recorder.count(of: .markdownRender), 0)

            // When
            XCTAssertNotNil(sut.finish(with: reply))

            // Then: what came after the finished blocks.
            XCTAssertEqual(recorder.count(of: .markdownRender), 1)
        }
    }

    // MARK: - Tests — Message

    func test_messageBubble_whileStreaming_isAsTallAsOnceItIsComplete() {
        // Given: the last paragraph has nothing to format.
        let source = "# A title\n\nText **bold**\n\nMore text\n\n```swift\nlet a = 1\nlet b = 2\n```\n\n"
            + "- one\n- two\n\nThe end"
        let message = ChatMessage(role: .assistant, content: source)

        // When
        let streaming = height(of: MessageBubbleView(message: message, isStreaming: true))
        let complete = height(of: MessageBubbleView(message: message))

        // Then
        XCTAssertEqual(streaming, complete, accuracy: 2)
    }

    func test_messageBubble_paragraphsThatAreTwoTexts_areAsTallAsOne() {
        let message = ChatMessage(role: .assistant, content: "First\n\nSecond\n\nThird")

        XCTAssertEqual(
            height(of: MessageBubbleView(message: message, isStreaming: true)),
            height(of: MessageBubbleView(message: message)),
            accuracy: 2
        )
    }

    // MARK: - Private

    private func prefixes(of reply: String) -> [String] {
        reply.unicodeScalars.indices.map { String(reply.unicodeScalars[...$0]) }
    }

    private func finishedBlocks(_ source: String) -> [MessageBlock] {
        StreamingMarkdown().update(with: source).finished.blocks
    }

    private func height(of view: some View) -> CGFloat {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 380, height: 10_000)).height
    }
}

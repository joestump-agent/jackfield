//
//  RenderedMarkdownCacheTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import XCTest
@testable import openclient_llm

@MainActor
final class RenderedMarkdownCacheTests: XCTestCase {
    private let id = UUID()

    // MARK: - Tests — Cache

    func test_markdown_sameMessageAndContent_isRenderedOnce() {
        // Given
        let sut = RenderedMarkdownCache()

        // When
        let rendered = sut.markdown(for: id, source: "# Title\n\nSome **bold** text")

        // Then
        XCTAssertEqual(rendered?.blocks.count, 2)
        XCTAssertEqual(sut.cachedMarkdown(for: id, source: "# Title\n\nSome **bold** text"), rendered)
    }

    func test_cachedMarkdown_changedContentOrOtherMessage_isMissing() {
        // Given
        let sut = RenderedMarkdownCache()
        _ = sut.markdown(for: id, source: "Before")

        // Then
        XCTAssertNil(sut.cachedMarkdown(for: id, source: "After"))
        XCTAssertNil(sut.cachedMarkdown(for: UUID(), source: "Before"))

        // When
        _ = sut.markdown(for: id, source: "After")

        // Then: a message keeps only its latest text.
        XCTAssertNotNil(sut.cachedMarkdown(for: id, source: "After"))
        XCTAssertNil(sut.cachedMarkdown(for: id, source: "Before"))
    }

    func test_markdown_tooLongToWaitFor_isLeftToTheCaller() async throws {
        // Given
        let sut = RenderedMarkdownCache()
        let source = String(repeating: "word ", count: RenderedMarkdownCache.immediateLimit / 5 + 1)

        // When / Then
        XCTAssertNil(sut.markdown(for: id, source: source))
        let renderedLater = await MarkdownParser.renderConcurrently(source)
        let rendered = try XCTUnwrap(renderedLater)
        sut.insert(rendered, for: id)
        XCTAssertEqual(sut.markdown(for: id, source: source), rendered)
    }

    func test_insert_beyondTheLimit_dropsWhatItHeld() {
        // Given
        let sut = RenderedMarkdownCache(costLimit: 20_000)
        let messages = (0..<100).map { _ in UUID() }

        // When
        let source = String(repeating: "word ", count: 200)
        for message in messages { _ = sut.markdown(for: message, source: source) }

        // Then
        let held = messages.filter { sut.cachedMarkdown(for: $0, source: source) != nil }
        XCTAssertLessThan(held.count, 10)
    }

    func test_render_matchesRenderingOffTheMainActor() async {
        let source = "# A\n\nText[^1] with `code`\n\n- one\n- **two**\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n[^1]: Note"

        let concurrent = await MarkdownParser.renderConcurrently(source)

        XCTAssertEqual(MarkdownParser.render(source), concurrent)
    }

    // MARK: - Tests — Message

    func test_messageBubble_firstLayout_isFormatted() {
        // Given
        let source = "# A long title that says something\n\n- one\n- two\n\n```swift\nlet a = 1\nlet b = 2\n```"
        let message = ChatMessage(role: .assistant, content: source)

        // When
        let first = height(of: MessageBubbleView(message: message))
        let plain = height(of: MessageBubbleView(message: message, isStreaming: true))

        // Then: the code block and the title make the formatted message taller than its plain text.
        XCTAssertGreaterThan(first, plain + 20)
    }

    // MARK: - Private

    private func height(of view: some View) -> CGFloat {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 380, height: 10_000)).height
    }
}

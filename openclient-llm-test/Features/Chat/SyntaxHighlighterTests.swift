//
//  SyntaxHighlighterTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import Synchronization
import XCTest
@testable import openclient_llm

@MainActor
final class SyntaxHighlighterTests: XCTestCase {
    // MARK: - Highlighting off the main thread

    func test_highlightedText_calledFromMainActor_runsEngineOffMainThread() async {
        // Given
        let log = EngineLog()
        let highlighter = makeHighlighter(log: log)

        // When
        _ = await highlighter.highlightedText(for: request("let a = 1"))

        // Then
        XCTAssertEqual(log.created.withLock { $0 }, [Call(code: "", isMainThread: false)])
        XCTAssertEqual(log.calls.withLock { $0 }, [Call(code: "let a = 1", isMainThread: false)])
    }

    func test_highlightedText_cancelledBeforeItsTurn_doesNoWork() async {
        // Given
        let log = EngineLog()
        let highlighter = makeHighlighter(log: log)
        let request = request("let a = 1")

        // When
        let task = Task { await highlighter.highlightedText(for: request) }
        task.cancel()
        let result = await task.value

        // Then
        XCTAssertNil(result)
        XCTAssertTrue(log.calls.withLock { $0 }.isEmpty)
    }

    // MARK: - Cache

    func test_finishedText_cachedBlock_doesNotCallEngineAgain() async {
        // Given
        let log = EngineLog()
        let highlighter = makeHighlighter(log: log)
        let request = request("let a = 1")
        let highlighted = await highlighter.highlightedText(for: request)

        // When
        let first = SyntaxHighlightedCode.finishedText(for: request, held: nil, highlighter: highlighter)
        let second = await highlighter.highlightedText(for: request)

        // Then
        XCTAssertNotNil(first)
        XCTAssertEqual(first, highlighted)
        XCTAssertEqual(second, highlighted)
        XCTAssertEqual(log.calls.withLock { $0 }.count, 1)
    }

    func test_cachedText_overSizeLimit_dropsEntries() async {
        // Given
        let log = EngineLog()
        let highlighter = makeHighlighter(cacheLimit: 10_000, log: log)
        let requests = (0..<20).map { request("\($0)" + String(repeating: "x", count: 1_000)) }

        // When
        for request in requests {
            _ = await highlighter.highlightedText(for: request)
        }

        // Then
        let cached = requests.filter { highlighter.cachedText(for: $0) != nil }
        XCTAssertFalse(cached.isEmpty)
        XCTAssertLessThan(cached.count, 5)
    }

    // MARK: - Stale results

    func test_finishedText_heldForOlderCodeOrColorScheme_isNotShown() {
        // Given
        let highlighter = makeHighlighter(log: EngineLog())
        let held = SyntaxHighlightedCode.Highlighted(
            request: request("let a = 1"),
            text: AttributedString("let a = 1")
        )

        // When
        let same = SyntaxHighlightedCode.finishedText(for: held.request, held: held, highlighter: highlighter)
        let newCode = SyntaxHighlightedCode.finishedText(
            for: request("let a = 12"),
            held: held,
            highlighter: highlighter
        )
        let newScheme = SyntaxHighlightedCode.finishedText(
            for: request("let a = 1", isDark: true),
            held: held,
            highlighter: highlighter
        )

        // Then
        XCTAssertEqual(same, held.text)
        XCTAssertNil(newCode)
        XCTAssertNil(newScheme)
    }

    // MARK: - Layout

    func test_syntaxHighlightedCode_colorsArrive_keepsItsSize() async {
        // Given
        let blocks: [(code: String, language: String)] = [
            ("func hello() -> String {\n    return \"Hello\"\n}", "swift"),
            ("# Title\n\n**strong** and _emphasis_\n\n- item\n", "markdown"),
            ("{\n  \"emoji\": \"👩‍💻\",\n\t\"名前\": null\n}\n\n", "json")
        ]

        for block in blocks {
            let highlighter = SyntaxHighlighter()
            let request = request(block.code, language: block.language)

            // When
            XCTAssertNil(highlighter.cachedText(for: request))
            let plain = size(of: block.code, language: block.language, highlighter: highlighter)
            _ = await highlighter.highlightedText(for: request)
            XCTAssertNotNil(highlighter.cachedText(for: request), block.language)
            let colored = size(of: block.code, language: block.language, highlighter: highlighter)

            // Then
            XCTAssertGreaterThan(plain.height, 0)
            XCTAssertEqual(plain.height, colored.height, accuracy: 0.01, block.language)
            XCTAssertEqual(plain.width, colored.width, accuracy: 0.5, block.language)
        }
    }

    // MARK: - Private

    private func request(
        _ code: String,
        language: String = "swift",
        isDark: Bool = false
    ) -> CodeHighlightRequest {
        CodeHighlightRequest(code: code, language: language, isDark: isDark)
    }

    private func makeHighlighter(
        cacheLimit: Int = SyntaxHighlighter.defaultCacheLimit,
        log: EngineLog
    ) -> SyntaxHighlighter {
        SyntaxHighlighter(cacheLimit: cacheLimit) { RecordingEngine(log: log) }
    }

    private func size(of code: String, language: String, highlighter: SyntaxHighlighter) -> CGSize {
        let view = SyntaxHighlightedCode(
            code: code,
            language: language,
            fontSize: 17,
            relativeTo: .body,
            highlighter: highlighter
        )
        .fixedSize()
        .environment(\.colorScheme, .light)
        return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 2_000, height: 2_000))
    }
}

// MARK: - Test double

nonisolated private struct Call: Equatable, Sendable {
    let code: String
    let isMainThread: Bool
}

nonisolated private final class EngineLog: Sendable {
    let created = Mutex<[Call]>([])
    let calls = Mutex<[Call]>([])
}

nonisolated private final class RecordingEngine: CodeHighlightEngine {
    private let log: EngineLog

    init(log: EngineLog) {
        self.log = log
        log.created.withLock { $0.append(Call(code: "", isMainThread: Thread.isMainThread)) }
    }

    func highlight(_ request: CodeHighlightRequest) -> AttributedString? {
        log.calls.withLock { $0.append(Call(code: request.code, isMainThread: Thread.isMainThread)) }
        return AttributedString(request.code)
    }
}

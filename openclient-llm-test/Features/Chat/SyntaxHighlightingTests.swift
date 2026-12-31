//
//  SyntaxHighlightingTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import XCTest
@testable import openclient_llm

@MainActor
final class SyntaxHighlightingTests: XCTestCase {
    func test_highlightedText_json_addsColorsAndKeepsEveryCharacter() async throws {
        // Given
        let code = #"{ "query": "weather", "limit": 3, "active": true }"#

        // When
        let highlighted = await highlightedText(for: code, language: "json", isDark: false)

        // Then
        let result = try XCTUnwrap(highlighted)
        XCTAssertEqual(String(result.characters), code)
        XCTAssertTrue(result.runs.contains { $0.foregroundColor != nil })
    }

    func test_highlightedText_noLanguage_detectsJSON() async throws {
        // Given / When
        let highlighted = await highlightedText(for: #"{"a":[1,2]}"#, language: nil, isDark: true)

        // Then
        let result = try XCTUnwrap(highlighted)
        XCTAssertEqual(String(result.characters), #"{"a":[1,2]}"#)
        XCTAssertTrue(result.runs.contains { $0.foregroundColor != nil })
    }

    func test_highlightedText_languageAlias_resolvesToHighlightLanguage() async throws {
        // Given / When
        let highlighted = await highlightedText(for: "let a = 1", language: "js", isDark: false)

        // Then
        let result = try XCTUnwrap(highlighted)
        XCTAssertTrue(result.runs.contains { $0.foregroundColor != nil })
    }

    func test_highlightedText_unsupportedLanguage_isPlain() async {
        // Given / When
        let result = await highlightedText(for: "let a = 1", language: "notalanguage", isDark: false)

        // Then
        XCTAssertNil(result)
    }

    func test_highlightedText_plainTextWithoutLanguage_isPlain() async {
        // Given / When
        let result = await highlightedText(for: "Overcast, 12 C", language: nil, isDark: false)

        // Then
        XCTAssertNil(result)
    }

    func test_highlightedText_markupLikeJSON_isShownUnchanged() async throws {
        // Given
        let code = #"{"a": "<b> &amp; &#39; \"q\"", "url": "https://example.test/a"}"#

        // When
        let highlighted = await highlightedText(for: code, language: "json", isDark: false)

        // Then
        let result = try XCTUnwrap(highlighted)
        XCTAssertEqual(String(result.characters), code)
    }

    func test_highlightedText_textOverLimit_isPlain() async {
        // Given
        let code = String(repeating: #"{"a":"b"},"#, count: SyntaxHighlighter.maximumCharacters / 10 + 1)

        // When
        let result = await highlightedText(for: code, language: "json", isDark: false)

        // Then
        XCTAssertNil(result)
    }

    func test_highlightedText_strongTheme_marksEmphasisWithoutAFont() async throws {
        // Given / When
        let highlighted = await highlightedText(for: "**strong** text", language: "markdown", isDark: false)

        // Then
        let result = try XCTUnwrap(highlighted)
        XCTAssertTrue(result.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
        XCTAssertFalse(result.runs.contains { $0.font != nil })
    }

    // MARK: - Private

    private func highlightedText(for code: String, language: String?, isDark: Bool) async -> AttributedString? {
        await SyntaxHighlighter.shared.highlightedText(
            for: CodeHighlightRequest(code: code, language: language, isDark: isDark)
        )
    }
}

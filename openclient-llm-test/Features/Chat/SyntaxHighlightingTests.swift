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
    func test_attributedString_json_addsColorsAndKeepsEveryCharacter() {
        // Given
        let code = #"{ "query": "weather", "limit": 3, "active": true }"#

        // When
        let result = SyntaxHighlighting.attributedString(for: code, language: "json", fontSize: 12, isDark: false)

        // Then
        XCTAssertEqual(String(result.characters), code)
        XCTAssertTrue(result.runs.contains { $0.foregroundColor != nil })
    }

    func test_attributedString_noLanguage_detectsJSON() {
        // Given / When
        let result = SyntaxHighlighting.attributedString(
            for: #"{"a":[1,2]}"#,
            language: nil,
            fontSize: 12,
            isDark: true
        )

        // Then
        XCTAssertEqual(String(result.characters), #"{"a":[1,2]}"#)
        XCTAssertTrue(result.runs.contains { $0.foregroundColor != nil })
    }

    func test_attributedString_languageAlias_resolvesToHighlightLanguage() {
        // Given / When
        let result = SyntaxHighlighting.attributedString(for: "let a = 1", language: "js", fontSize: 12, isDark: false)

        // Then
        XCTAssertTrue(result.runs.contains { $0.foregroundColor != nil })
    }

    func test_attributedString_unsupportedLanguage_isPlain() {
        // Given / When
        let result = SyntaxHighlighting.attributedString(
            for: "let a = 1",
            language: "notalanguage",
            fontSize: 12,
            isDark: false
        )

        // Then
        XCTAssertEqual(String(result.characters), "let a = 1")
        XCTAssertFalse(result.runs.contains { $0.foregroundColor != nil })
    }

    func test_attributedString_plainTextWithoutLanguage_isPlain() {
        // Given / When
        let result = SyntaxHighlighting.attributedString(
            for: "Overcast, 12 C",
            language: nil,
            fontSize: 12,
            isDark: false
        )

        // Then
        XCTAssertEqual(String(result.characters), "Overcast, 12 C")
        XCTAssertFalse(result.runs.contains { $0.foregroundColor != nil })
    }

    func test_attributedString_markupLikeJSON_isShownUnchanged() {
        // Given
        let code = #"{"a": "<b> &amp; &#39; \"q\"", "url": "https://example.test/a"}"#

        // When
        let result = SyntaxHighlighting.attributedString(for: code, language: "json", fontSize: 12, isDark: false)

        // Then
        XCTAssertEqual(String(result.characters), code)
    }

    func test_attributedString_textOverLimit_isPlain() {
        // Given
        let code = String(repeating: #"{"a":"b"},"#, count: SyntaxHighlighting.maximumCharacters / 10 + 1)

        // When
        let result = SyntaxHighlighting.attributedString(for: code, language: "json", fontSize: 12, isDark: false)

        // Then
        XCTAssertEqual(String(result.characters), code)
        XCTAssertFalse(result.runs.contains { $0.foregroundColor != nil })
    }
}

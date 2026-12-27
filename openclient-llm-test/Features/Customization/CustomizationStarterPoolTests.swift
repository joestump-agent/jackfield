//
//  CustomizationStarterPoolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Customization Starter Pool Tests
//
// Parsing and sanitizing the starter-pool answer: tolerant JSON location, the starter length
// rule, the icon allow-list and fallback, duplicate removal and empty-pool rejection.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

@MainActor
final class CustomizationStarterPoolTests: XCTestCase {
    // MARK: - Tests

    func test_parse_plainJsonObject_returnsValidatedStarters() {
        // Given
        let answer = #"{"starters": [{"icon": "lightbulb", "text": "Plan a trip"}, "# +
            #"{"icon": "globe", "text": "Find a place"}]}"#

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertEqual(
            pool?.starters,
            [
                CustomizationStarter(icon: "lightbulb", text: "Plan a trip"),
                CustomizationStarter(icon: "globe", text: "Find a place")
            ]
        )
    }

    func test_parse_unknownIcon_fallsBackToDefaultStarterIcon() {
        // Given
        let answer = #"{"starters": [{"icon": "not.in.allowlist", "text": "Plan a trip"}]}"#

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertEqual(pool?.starters.first?.icon, CustomizationPrompt.defaultStarterIcon)
        XCTAssertEqual(pool?.starters.first?.icon, "sparkles")
    }

    func test_parse_missingIcon_fallsBackToDefaultStarterIcon() {
        // Given
        let answer = #"{"starters": [{"text": "Plan a trip"}]}"#

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertEqual(pool?.starters.first?.icon, CustomizationPrompt.defaultStarterIcon)
    }

    func test_parse_iconWithSurroundingWhitespaceAndDifferentCase_resolvesAllowlistName() {
        // Given
        let answer = #"{"starters": [{"icon": "  LIGHTBULB ", "text": "Plan a trip"}]}"#

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertEqual(pool?.starters.first?.icon, "lightbulb")
    }

    func test_parse_textOverLimit_dropsStarter() {
        // Given
        let longText = String(repeating: "a", count: CustomizationPrompt.starterCharacterLimit + 1)
        let answer = "{\"starters\": [{\"icon\": \"lightbulb\", \"text\": \"\(longText)\"}]}"

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertNil(pool)
    }

    func test_parse_duplicateText_ignoresCaseAndKeepsFirstStarter() {
        // Given
        let answer = #"{"starters": [{"icon": "lightbulb", "text": "Plan a trip"}, "# +
            #"{"icon": "globe", "text": "PLAN A TRIP"}]}"#

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertEqual(pool?.starters, [CustomizationStarter(icon: "lightbulb", text: "Plan a trip")])
    }

    func test_parse_multilineText_collapsesToSingleLine() {
        // Given
        let answer = "{\"starters\": [{\"icon\": \"lightbulb\", \"text\": \"Plan\\na trip\"}]}"

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertEqual(pool?.starters.first?.text, "Plan a trip")
    }

    func test_parse_emptyStarters_returnsNil() {
        // Given
        let answer = #"{"starters": []}"#

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertNil(pool)
    }

    func test_parse_noJsonObject_returnsNil() {
        // Given
        let answer = "No JSON here at all"

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertNil(pool)
    }

    func test_parse_strayObjectInProseBeforeJson_skipsItAndReturnsStarters() {
        // Given
        let answer = #"Format: {"note": "ignore"} then {"starters": [{"icon": "map", "text": "Plan a trip"}]}"#

        // When
        let pool = CustomizationStarterPool.parse(from: answer)

        // Then
        XCTAssertEqual(pool?.starters, [CustomizationStarter(icon: "map", text: "Plan a trip")])
    }
}

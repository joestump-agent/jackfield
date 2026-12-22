//
//  CustomizationMetadataTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Customization Metadata Tests
//
// Parsing and sanitizing the metadata answer: tolerant JSON location, control characters, the
// title and tag length rules, the tag cap and the nullable project.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

@MainActor
final class CustomizationMetadataTests: XCTestCase {
    // MARK: - Tests

    func test_parse_plainJsonObject_returnsSanitizedFields() {
        // Given
        let answer = #"{"title": "Trip planning", "tags": ["travel", "japan"], "project": "Trips"}"#

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.title, "Trip planning")
        XCTAssertEqual(metadata?.tags, ["travel", "japan"])
        XCTAssertEqual(metadata?.project, "Trips")
    }

    func test_parse_codeFencedJson_returnsFields() {
        // Given
        let answer = """
        Here you go:
        ```json
        {"title": "Trip", "tags": [], "project": null}
        ```
        """

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.title, "Trip")
        XCTAssertEqual(metadata?.tags, [])
        XCTAssertNil(metadata?.project)
    }

    func test_parse_proseAroundJson_returnsFields() {
        // Given
        let answer = #"Sure! {"title": "Trip", "tags": ["a"], "project": null} Hope that helps!"#

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.title, "Trip")
        XCTAssertEqual(metadata?.tags, ["a"])
    }

    func test_parse_controlCharacters_stripsThem() {
        // Given
        let answer = "{\"title\": \"Trip\\u0001planning\", \"tags\": [\"travel\"], \"project\": null}"

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.title, "Trip planning")
        XCTAssertEqual(metadata?.tags, ["travel"])
    }

    func test_parse_multilineTitle_collapsesToSingleLine() {
        // Given
        let answer = "{\"title\": \"Trip\\nplanning\\n\", \"tags\": [], \"project\": null}"

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.title, "Trip planning")
    }

    func test_parse_titleOverLimit_rejectsTitle() {
        // Given
        let longTitle = String(repeating: "a", count: CustomizationPrompt.titleCharacterLimit + 1)
        let answer = "{\"title\": \"\(longTitle)\", \"tags\": [\"travel\"], \"project\": null}"

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertNil(metadata?.title)
        XCTAssertEqual(metadata?.tags, ["travel"])
    }

    func test_parse_moreThanThreeTags_keepsFirstThree() {
        // Given
        let answer = #"{"title": "Trip", "tags": ["a", "b", "c", "d", "e"], "project": null}"#

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.tags, ["a", "b", "c"])
    }

    func test_parse_tagOverLimit_dropsTag() {
        // Given
        let longTag = String(repeating: "t", count: CustomizationPrompt.tagCharacterLimit + 1)
        let answer = "{\"title\": \"Trip\", \"tags\": [\"short\", \"\(longTag)\"], \"project\": null}"

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.tags, ["short"])
    }

    func test_parse_missingFields_toleratesThem() {
        // Given
        let answer = #"{"title": "Trip"}"#

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.title, "Trip")
        XCTAssertEqual(metadata?.tags, [])
        XCTAssertNil(metadata?.project)
    }

    func test_parse_noJsonObject_returnsNil() {
        // Given
        let answer = "No JSON here at all"

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertNil(metadata)
    }

    func test_parse_strayBracesInProseBeforeJson_skipsThemAndReturnsFields() {
        // Given
        let answer = #"Use {name} as a placeholder, or {}. {"title": "Trip", "tags": ["a"], "project": null}"#

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.title, "Trip")
        XCTAssertEqual(metadata?.tags, ["a"])
    }

    func test_parse_emptyObjectOnly_returnsNil() {
        // Given
        let answer = "Nothing to add {}"

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertNil(metadata)
    }

    func test_parse_duplicateTags_ignoresCaseAndKeepsFirst() {
        // Given
        let answer = #"{"title": "Trip", "tags": ["Travel", "travel", "TRAVEL", "japan"]}"#

        // When
        let metadata = CustomizationMetadata.parse(from: answer)

        // Then
        XCTAssertEqual(metadata?.tags, ["Travel", "japan"])
    }
}

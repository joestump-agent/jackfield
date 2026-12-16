//
//  KagentChatScrollTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import CoreGraphics
import XCTest
@testable import openclient_llm

/// When a kagent chat counts as scrolled to its end, with the geometry an iPhone reported.
@MainActor
final class KagentChatScrollTests: XCTestCase {
    func test_isAtBottom_longTranscriptAtItsEnd_isTrue() {
        // Given: 1868 points of transcript under a 151 point composer inset, scrolled all the way.
        // When / Then
        XCTAssertTrue(KagentChatContent.isAtBottom(visibleMaxY: 2019, contentHeight: 1868, bottomInset: 151))
    }

    func test_isAtBottom_transcriptShorterThanTheScreen_isTrue() {
        // Given: an empty chat, whose bottom anchor pushes the offset far above zero.
        // When / Then
        XCTAssertTrue(KagentChatContent.isAtBottom(visibleMaxY: 788, contentHeight: 32, bottomInset: 151))
    }

    func test_isAtBottom_scrolledAwayFromTheEnd_isFalse() {
        // Given: the same long transcript, a screen above its end.
        // When / Then
        XCTAssertFalse(KagentChatContent.isAtBottom(visibleMaxY: 1402, contentHeight: 1868, bottomInset: 151))
    }

    func test_isAtBottom_withinMostOfALineOfTheEnd_isTrue() {
        // When / Then
        XCTAssertTrue(KagentChatContent.isAtBottom(visibleMaxY: 1990, contentHeight: 1868, bottomInset: 151))
        XCTAssertFalse(KagentChatContent.isAtBottom(visibleMaxY: 1970, contentHeight: 1868, bottomInset: 151))
    }
}

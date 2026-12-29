//
//  ToolOutputEscapingTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class ToolOutputEscapingTests: XCTestCase {
    func test_escapingControls_mixedControlCharacters_replacedWithEscapeSequences() {
        // Given
        let input = "a\nb\u{1B}\tc"

        // When
        let escaped = ToolOutputEscaping.escapingControls(in: input)

        // Then
        XCTAssertEqual(escaped, #"a\nb\x1B\tc"#)
    }

    func test_escapingControls_plainText_returnedUnchanged() {
        // Given
        let input = "./  (3 items)   Sources/   readme.txt  (12 KB)"

        // When
        let escaped = ToolOutputEscaping.escapingControls(in: input)

        // Then
        XCTAssertEqual(escaped, input)
    }
}

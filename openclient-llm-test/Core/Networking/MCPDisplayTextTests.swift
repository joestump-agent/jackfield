//
//  MCPDisplayTextTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class MCPDisplayTextTests: XCTestCase {
    func test_prettyPrintedJSON_object_indentsAndKeepsKeyOrder() throws {
        // Given / When
        let formatted = MCPDisplayText.prettyPrintedJSON(#"{"b":1,"a":{"c":"https:\/\/example.test"}}"#)

        // Then
        XCTAssertEqual(
            try XCTUnwrap(formatted),
            "{\n  \"b\" : 1,\n  \"a\" : {\n    \"c\" : \"https://example.test\"\n  }\n}"
        )
    }

    func test_prettyPrintedJSON_array_indents() throws {
        // Given / When / Then
        XCTAssertEqual(try XCTUnwrap(MCPDisplayText.prettyPrintedJSON("[1,2]")), "[\n  1,\n  2\n]")
    }

    func test_prettyPrintedJSON_scalarFragment_returnsNil() {
        // Given / When / Then
        XCTAssertNil(MCPDisplayText.prettyPrintedJSON("\"text\""))
        XCTAssertNil(MCPDisplayText.prettyPrintedJSON("42"))
    }

    func test_prettyPrintedJSON_plainText_returnsNil() {
        // Given / When / Then
        XCTAssertNil(MCPDisplayText.prettyPrintedJSON("Overcast, 12 C"))
        XCTAssertNil(MCPDisplayText.prettyPrintedJSON("{not json"))
    }

    func test_isJSON_objectOrArray_isTrue() {
        // Given / When / Then
        XCTAssertTrue(MCPDisplayText.isJSON("{}"))
        XCTAssertTrue(MCPDisplayText.isJSON("[]"))
        XCTAssertFalse(MCPDisplayText.isJSON("42"))
        XCTAssertFalse(MCPDisplayText.isJSON(""))
    }
}

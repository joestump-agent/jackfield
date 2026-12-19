//
//  TodosToolTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class TodosToolTests: XCTestCase {
    // MARK: - Tests — definition

    func test_definition_isRegisteredAsAlwaysAllowedBuiltIn() {
        // Given
        let sut = TodosTool()

        // Then
        XCTAssertEqual(sut.definition.function.name, "todos")
        XCTAssertEqual(sut.definition.function.parameters.required, ["todos"])
        XCTAssertEqual(BuiltInTool(rawValue: "todos"), .todos)
        XCTAssertEqual(BuiltInTool.todos.defaultPermission, .alwaysAllow)
        XCTAssertTrue(BuiltInTool.todos.isDefaultEnabled)
    }

    func test_definition_advertisesItemPropertiesAndStatuses() throws {
        // Given
        let sut = TodosTool()

        // When
        let todosProperty = try XCTUnwrap(sut.definition.function.parameters.properties["todos"])
        let items = try XCTUnwrap(todosProperty.items)
        let status = try XCTUnwrap(items.properties?["status"])

        // Then
        XCTAssertEqual(todosProperty.type, "array")
        XCTAssertEqual(items.type, "object")
        XCTAssertEqual(items.required, ["content", "status"])
        XCTAssertEqual(status.enum, ["pending", "in_progress", "completed"])
    }

    // MARK: - Tests — execute

    func test_execute_validList_returnsNumberedListWithCompletionSummary() async throws {
        // Given
        let sut = TodosTool()

        // When
        let arguments = #"{"todos":["#
            + #"{"content":"Draft","status":"completed"},"#
            + #"{"content":"Write","status":"in_progress"},"#
            + #"{"content":"Proofread","status":"pending"}]}"#
        let result = try await sut.execute(arguments: arguments)

        // Then
        XCTAssertTrue(result.text.contains("1 of 3 complete"))
        XCTAssertTrue(result.text.contains("1. [completed] Draft"))
        XCTAssertTrue(result.text.contains("2. [in progress] Write"))
        XCTAssertTrue(result.text.contains("3. [pending] Proofread"))
        XCTAssertFalse(result.isEphemeral)
    }

    func test_execute_emptyList_clearsTheChecklist() async throws {
        // Given
        let sut = TodosTool()

        // When
        let result = try await sut.execute(arguments: #"{"todos":[]}"#)

        // Then
        XCTAssertEqual(result.text, String(localized: "Task list cleared."))
    }

    func test_execute_contentWithSurroundingWhitespace_isTrimmed() async throws {
        // Given
        let sut = TodosTool()

        // When
        let result = try await sut.execute(
            arguments: #"{"todos":[{"content":"  Draft the outline  ","status":"pending"}]}"#
        )

        // Then
        XCTAssertTrue(result.text.contains("1. [pending] Draft the outline"))
    }

    func test_execute_registeredInDefaultRegistry() async throws {
        // Given
        let registry = ToolRegistry.default()

        // When / Then
        XCTAssertTrue(registry.definitions.contains { $0.function.name == "todos" })
    }

    // MARK: - Tests — validation errors

    func test_execute_malformedJSON_throwsInvalidArguments() async {
        // Given
        let sut = TodosTool()

        // When / Then
        do {
            _ = try await sut.execute(arguments: "{not json")
            XCTFail("Expected malformed JSON to fail")
        } catch {
            XCTAssertEqual(error as? TodosToolError, .invalidArguments)
        }
    }

    func test_execute_missingTodosArray_throwsMissingTodos() async {
        // Given
        let sut = TodosTool()

        // When / Then
        do {
            _ = try await sut.execute(arguments: #"{}"#)
            XCTFail("Expected a missing todos array to fail")
        } catch {
            XCTAssertEqual(error as? TodosToolError, .missingTodos)
        }
    }

    func test_execute_unknownStatus_throwsInvalidArguments() async {
        // Given
        let sut = TodosTool()

        // When / Then
        do {
            _ = try await sut.execute(arguments: #"{"todos":[{"content":"Draft","status":"doing"}]}"#)
            XCTFail("Expected an unknown status to fail")
        } catch {
            XCTAssertEqual(error as? TodosToolError, .invalidArguments)
        }
    }

    func test_execute_blankContent_throwsEmptyContent() async {
        // Given
        let sut = TodosTool()

        // When / Then
        do {
            _ = try await sut.execute(arguments: #"{"todos":[{"content":"   ","status":"pending"}]}"#)
            XCTFail("Expected blank content to fail")
        } catch {
            XCTAssertEqual(error as? TodosToolError, .emptyContent)
        }
    }

    func test_execute_overlongContent_throwsContentTooLong() async {
        // Given
        let sut = TodosTool()
        let longContent = String(repeating: "a", count: TodosTool.maximumContentLength + 1)

        // When / Then
        do {
            _ = try await sut.execute(arguments: #"{"todos":[{"content":"\#(longContent)","status":"pending"}]}"#)
            XCTFail("Expected overlong content to fail")
        } catch {
            XCTAssertEqual(error as? TodosToolError, .contentTooLong(limit: TodosTool.maximumContentLength))
        }
    }

    func test_execute_moreThanMaximumItems_throwsTooManyItems() async {
        // Given
        let sut = TodosTool()
        let items = (1...TodosTool.maximumItems + 1).map { #"{"content":"Task \#($0)","status":"pending"}"# }
        let arguments = #"{"todos":[\#(items.joined(separator: ","))]}"#

        // When / Then
        do {
            _ = try await sut.execute(arguments: arguments)
            XCTFail("Expected more than the maximum items to fail")
        } catch {
            XCTAssertEqual(error as? TodosToolError, .tooManyItems(limit: TodosTool.maximumItems))
        }
    }

    func test_execute_multipleInProgress_throwsMultipleInProgress() async {
        // Given
        let sut = TodosTool()

        // When / Then
        do {
            _ = try await sut.execute(
                arguments: #"{"todos":[{"content":"A","status":"in_progress"},{"content":"B","status":"in_progress"}]}"#
            )
            XCTFail("Expected multiple in-progress todos to fail")
        } catch {
            XCTAssertEqual(error as? TodosToolError, .multipleInProgress)
        }
    }
}

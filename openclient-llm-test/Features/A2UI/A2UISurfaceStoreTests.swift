//
//  A2UISurfaceStoreTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import Foundation
import OrderedCollections
import OrderedJSON
import XCTest

@testable import openclient_llm

@MainActor
final class A2UISurfaceStoreTests: XCTestCase {
    // MARK: - Properties

    private let basicCatalogID = "https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json"

    // MARK: - Helpers

    private func makeStore(actionTransport: (any A2UIActionTransport)? = nil) -> A2UISurfaceStore {
        A2UISurfaceStore(actionTransport: actionTransport)
    }

    private func data(_ json: String) -> Data {
        Data(json.utf8)
    }

    // MARK: - Create surface

    func test_applyBatch_createSurface_exposesTheSurfaceByID() throws {
        // Given
        let store = makeStore()
        let batch = [
            data(
                """
                {"version": "1.0", "createSurface": {
                    "surfaceId": "gallery-simple-text",
                    "catalogId": "\(basicCatalogID)"
                }}
                """
            )
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertTrue(errors.isEmpty)
        let surface = try XCTUnwrap(store.surface(id: "gallery-simple-text"))
        XCTAssertEqual(surface.protocolVersion, .v10)
        XCTAssertEqual(store.surfaces["gallery-simple-text"]?.surfaceID, "gallery-simple-text")
        XCTAssertNil(store.surface(id: "missing-surface"))
    }

    // MARK: - Component replacement

    func test_applyBatch_updateComponents_replacesTheComponentSet() throws {
        // Given
        let store = makeStore()
        let batch = [
            data(
                """
                {"version": "1.0", "createSurface": {
                    "surfaceId": "s1", "catalogId": "\(basicCatalogID)"
                }}
                """
            ),
            data(
                """
                {"version": "1.0", "updateComponents": {"surfaceId": "s1", "components": [
                    {"id": "root", "component": "Text", "text": "# Hello"}
                ]}}
                """
            ),
            data(
                """
                {"version": "1.0", "updateComponents": {"surfaceId": "s1", "components": [
                    {"id": "root", "component": "Column", "children": ["header", "body"]},
                    {"id": "header", "component": "Text", "text": "Header"},
                    {"id": "body", "component": "Text", "text": "Body"}
                ]}}
                """
            ),
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertTrue(errors.isEmpty)
        let surface = try XCTUnwrap(store.surface(id: "s1"))
        XCTAssertEqual(surface.componentsModel.get("root")?.type, "Column")
        XCTAssertNotNil(surface.componentsModel.get("header"))
        XCTAssertNotNil(surface.componentsModel.get("body"))
    }

    // MARK: - Data model patch

    func test_applyBatch_updateDataModel_patchesTheDataModel() throws {
        // Given
        let store = makeStore()
        let batch = [
            data(
                """
                {"version": "1.0", "createSurface": {
                    "surfaceId": "s1", "catalogId": "\(basicCatalogID)"
                }}
                """
            ),
            data(
                """
                {"version": "1.0", "updateDataModel": {"surfaceId": "s1", "value": {
                    "storeName": "Sunrise Coffee", "total": 11.66
                }}}
                """
            ),
            data(
                """
                {"version": "1.0", "updateDataModel": {"surfaceId": "s1",
                    "path": "/storeName", "value": "Solar Coffee"}}
                """
            ),
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertTrue(errors.isEmpty)
        let surface = try XCTUnwrap(store.surface(id: "s1"))
        XCTAssertEqual(surface.dataModel.get("/storeName"), .string("Solar Coffee"))
        XCTAssertEqual(surface.dataModel.get("/total"), .number(11.66))
    }

    // MARK: - Delete

    func test_applyBatch_deleteSurface_removesTheSurface() throws {
        // Given
        let store = makeStore()
        let batch = [
            data(
                """
                {"version": "1.0", "createSurface": {
                    "surfaceId": "keep", "catalogId": "\(basicCatalogID)"
                }}
                """
            ),
            data(
                """
                {"version": "1.0", "createSurface": {
                    "surfaceId": "remove", "catalogId": "\(basicCatalogID)"
                }}
                """
            ),
            data(
                """
                {"version": "1.0", "deleteSurface": {"surfaceId": "remove"}}
                """
            ),
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertTrue(errors.isEmpty)
        XCTAssertNil(store.surface(id: "remove"))
        XCTAssertNotNil(store.surface(id: "keep"))
        XCTAssertEqual(Set(store.surfaces.keys), ["keep"])
    }

    // MARK: - Action envelope

    func test_makeActionMessage_buildsTheRendererActionEnvelope() throws {
        // Given
        let store = makeStore()
        _ = store.apply(
            batch: [
                data(
                    """
                    {"version": "1.0", "createSurface": {
                        "surfaceId": "s1", "catalogId": "\(basicCatalogID)"
                    }}
                    """
                )
            ])

        // When
        let message = store.makeActionMessage(
            name: "submit-order",
            surfaceID: "s1",
            sourceComponentID: "submit-button",
            context: ["item": .string("latte")],
            userMessage: "Order placed",
            timestamp: "2026-12-19T10:00:00Z"
        )
        let encoded = try JSONEncoder().encode(message)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        // Then
        XCTAssertEqual(json["version"] as? String, "1.0")
        let action = try XCTUnwrap(json["action"] as? [String: Any])
        XCTAssertEqual(action["name"] as? String, "submit-order")
        XCTAssertEqual(action["surfaceId"] as? String, "s1")
        XCTAssertEqual(action["sourceComponentId"] as? String, "submit-button")
        XCTAssertEqual(action["timestamp"] as? String, "2026-12-19T10:00:00Z")
        XCTAssertEqual(action["userMessage"] as? String, "Order placed")
        let context = try XCTUnwrap(action["context"] as? [String: Any])
        XCTAssertEqual(context["item"] as? String, "latte")
    }

    func test_sendAction_withoutTransport_throwsUnconfigured() async throws {
        // Given
        let store = makeStore()
        let message = store.makeActionMessage(
            name: "tap", surfaceID: "s1", sourceComponentID: "root")

        // When / Then
        await assertThrows(A2UIActionTransportError.unconfigured) {
            try await store.send(action: message)
        }
    }

    func test_sendAction_withTransport_deliversTheEnvelope() async throws {
        // Given
        let transport = MockA2UIActionTransport()
        let store = makeStore(actionTransport: transport)
        let message = store.makeActionMessage(
            name: "tap", surfaceID: "s1", sourceComponentID: "root")

        // When
        try await store.send(action: message)

        // Then
        XCTAssertEqual(transport.sentMessages.count, 1)
        if case .action(let action) = transport.sentMessages[0] {
            XCTAssertEqual(action.name, "tap")
            XCTAssertEqual(action.surfaceID, "s1")
        } else {
            XCTFail("Expected an action envelope, got \(transport.sentMessages[0])")
        }
    }

    // MARK: - Capabilities

    func test_rendererCapabilities_advertisesVersion10CatalogIDs() throws {
        // Given
        let store = makeStore()

        // When
        let capabilities = try store.rendererCapabilities()

        // Then
        guard case .object(let versionCapabilities) = capabilities else {
            return XCTFail("Expected a capabilities object, got \(capabilities)")
        }
        guard case .object(let versionOne) = try XCTUnwrap(versionCapabilities["1.0"]) else {
            return XCTFail("Expected version 1.0 capabilities, got \(versionCapabilities)")
        }
        guard case .array(let catalogIDs) = try XCTUnwrap(versionOne["supportedCatalogIds"])
        else {
            return XCTFail("Expected supportedCatalogIds, got \(versionOne)")
        }
        XCTAssertTrue(catalogIDs.contains(.string(basicCatalogID)))
    }

    // MARK: - Malformed input

    func test_applyBatch_malformedBytes_reportsErrorAndKeepsApplying() throws {
        // Given
        let store = makeStore()
        let batch = [
            data("not json at all {{{"),
            data(
                """
                {"version": "1.0", "createSurface": {
                    "surfaceId": "s1", "catalogId": "\(basicCatalogID)"
                }}
                """
            ),
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors.first?.messageIndex, 0)
        XCTAssertNotNil(store.surface(id: "s1"))
    }

    func test_applyBatch_unknownProtocolVersion_reportsErrorWithoutCrashing() throws {
        // Given
        let store = makeStore()
        let batch = [
            data(
                """
                {"version": "9.9", "createSurface": {
                    "surfaceId": "s1", "catalogId": "\(basicCatalogID)"
                }}
                """
            )
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors.first?.messageIndex, 0)
        XCTAssertNil(store.surface(id: "s1"))
    }

    func test_applyBatch_updateComponentsForMissingSurface_reportsProcessingError() throws {
        // Given
        let store = makeStore()
        let batch = [
            data(
                """
                {"version": "1.0", "updateComponents": {"surfaceId": "ghost", "components": [
                    {"id": "root", "component": "Text", "text": "Nowhere"}
                ]}}
                """
            )
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors.first?.messageIndex, 0)
        XCTAssertEqual(errors.first?.surfaceID, "ghost")
        XCTAssertFalse(errors.first?.reason.isEmpty ?? true)
    }

    // MARK: - Helpers

    private func assertThrows(
        _ expected: A2UIActionTransportError,
        _ block: () async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            try await block()
            XCTFail("Expected \(expected), but no error was thrown", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? A2UIActionTransportError, expected, file: file, line: line)
        }
    }
}

// MARK: - MockA2UIActionTransport

private final class MockA2UIActionTransport: A2UIActionTransport, @unchecked Sendable {
    // Safety: the transport is only exercised from the main actor inside the test, so
    // `sentMessages` is never mutated concurrently.
    var sentMessages: [RendererToAgentMessage] = []

    func send(_ message: RendererToAgentMessage) async throws {
        sentMessages.append(message)
    }
}

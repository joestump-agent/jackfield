//
//  JackfieldCatalogTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import A2UISwiftUI
import BasicCatalogSwiftUI
import Foundation
import OrderedCollections
import OrderedJSON
import SwiftProtobuf
import XCTest

@testable import openclient_llm

@MainActor
final class JackfieldCatalogTests: XCTestCase {
    // MARK: - Properties

    private let jackfieldCatalogIDV10 =
        "https://joestump-agent.github.io/jackfield/catalogs/v1_0/jackfield/catalog.json"
    private let jackfieldCatalogIDV09 =
        "https://joestump-agent.github.io/jackfield/catalogs/v0_9/jackfield/catalog.json"
    private let jackfieldCatalogIDV091 =
        "https://joestump-agent.github.io/jackfield/catalogs/v0_9_1/jackfield/catalog.json"
    private let basicCatalogIDV10 = "https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json"

    private let expectedComponentNames: Set<String> = [
        "Text", "Image", "Icon", "Video", "AudioPlayer", "Row", "Column", "List", "Card",
        "Tabs", "Modal", "Divider", "Button", "TextField", "CheckBox", "ChoicePicker",
        "Slider", "DateTimeInput",
    ]

    // MARK: - Helpers

    private func data(_ json: String) -> Data {
        Data(json.utf8)
    }

    private func swiftUICatalogs() -> [String: Catalog<ComponentImplementation>] {
        Dictionary(
            (BasicCatalogImplementation.allCatalogs + JackfieldCatalog.allCatalogs).map {
                ($0.id, $0)
            },
            uniquingKeysWith: { _, last in last })
    }

    // MARK: - Catalog registration

    func test_makeCatalog_v10_registersTheJackfieldCatalogIDAndEveryComponent() throws {
        // Given
        let catalog = JackfieldCatalog.makeCatalog(version: .v10)

        // When / Then
        XCTAssertEqual(catalog.id, jackfieldCatalogIDV10)
        XCTAssertEqual(catalog.protocolVersion, "1.0")
        XCTAssertEqual(Set(catalog.components.keys), expectedComponentNames)
        // The v1.0 catalog auto-adds the @index function, and keeps the basic functions.
        XCTAssertNotNil(catalog.functions["@index"])
        for name in ["formatNumber", "formatCurrency", "pluralize", "openUrl", "formatString"] {
            XCTAssertNotNil(catalog.functions[name], "Missing function \(name)")
        }
    }

    func test_makeCatalog_v09Family_usesTheVersionSpecificIDsAndThemeSchema() throws {
        // Given / When
        let v09Catalog = JackfieldCatalog.makeCatalog(version: .v09)
        let v091Catalog = JackfieldCatalog.makeCatalog(version: .v091)

        // Then
        XCTAssertEqual(v09Catalog.id, jackfieldCatalogIDV09)
        XCTAssertEqual(v091Catalog.id, jackfieldCatalogIDV091)
        XCTAssertNotNil(v09Catalog.themeSchema)
        XCTAssertNotNil(v091Catalog.themeSchema)
        XCTAssertEqual(Set(v09Catalog.components.keys), expectedComponentNames)
    }

    func test_allCatalogs_coversEverySupportedProtocolVersion() throws {
        // Given / When
        let catalogs = JackfieldCatalog.allCatalogs

        // Then
        XCTAssertEqual(
            catalogs.map(\.id),
            A2UIProtocolVersion.allCases.map { JackfieldCatalog.catalogURI(version: $0) })
        XCTAssertEqual(
            catalogs.map { $0.protocolVersion ?? "<nil>" },
            A2UIProtocolVersion.allCases.map(\.rawValue))
    }

    // MARK: - Surface resolution

    func test_surfaceCreatedWithJackfieldCatalog_bindsToTheJackfieldCatalog() throws {
        // Given
        let store = A2UISurfaceStore()
        let batch = [
            data(
                """
                {"version": "1.0", "createSurface": {
                    "surfaceId": "jackfield-surface",
                    "catalogId": "\(jackfieldCatalogIDV10)"
                }}
                """
            ),
            data(
                """
                {"version": "1.0", "updateComponents": {"surfaceId": "jackfield-surface", "components": [
                    {"id": "root", "component": "Column", "children": ["title"]},
                    {"id": "title", "component": "Text", "text": "Hello"}
                ]}}
                """
            ),
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertTrue(errors.isEmpty)
        let surface = try XCTUnwrap(store.surface(id: "jackfield-surface"))
        XCTAssertEqual(surface.protocolVersion, .v10)
        XCTAssertEqual(surface.defaultCatalogID, jackfieldCatalogIDV10)
        let root = try XCTUnwrap(surface.rootNode)
        XCTAssertEqual(root.catalogID, jackfieldCatalogIDV10)
        let implementation = Surface.implementation(
            for: root, using: swiftUICatalogs(), defaultCatalogID: surface.defaultCatalogID)
        XCTAssertEqual(implementation?.name, "Column")
    }

    func test_surfaceCreatedWithBasicCatalog_stillResolvesTheBasicCatalog() throws {
        // Given
        let store = A2UISurfaceStore()
        let batch = [
            data(
                """
                {"version": "1.0", "createSurface": {
                    "surfaceId": "basic-surface",
                    "catalogId": "\(basicCatalogIDV10)"
                }}
                """
            ),
            data(
                """
                {"version": "1.0", "updateComponents": {"surfaceId": "basic-surface", "components": [
                    {"id": "root", "component": "Card", "child": "body"},
                    {"id": "body", "component": "Text", "text": "Fallback"}
                ]}}
                """
            ),
        ]

        // When
        let errors = store.apply(batch: batch)

        // Then
        XCTAssertTrue(errors.isEmpty)
        let surface = try XCTUnwrap(store.surface(id: "basic-surface"))
        XCTAssertEqual(surface.defaultCatalogID, basicCatalogIDV10)
        let root = try XCTUnwrap(surface.rootNode)
        XCTAssertEqual(root.catalogID, basicCatalogIDV10)
        let implementation = Surface.implementation(
            for: root, using: swiftUICatalogs(), defaultCatalogID: surface.defaultCatalogID)
        XCTAssertEqual(implementation?.name, "Card")
    }

    // MARK: - Capabilities

    func test_rendererCapabilities_advertisesBasicAndJackfieldCatalogIDs() throws {
        // Given
        let store = A2UISurfaceStore()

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
        XCTAssertTrue(catalogIDs.contains(.string(basicCatalogIDV10)))
        XCTAssertTrue(catalogIDs.contains(.string(jackfieldCatalogIDV10)))
    }

    func test_catalogIDs_matchWhatTheStoreAdvertises() throws {
        // Given: the ids every A2A message advertises, and what the SDK writes for the store.
        let metadata = KagentTurnEventMapper.a2uiRendererMetadata(catalogIDs: JackfieldCatalog.catalogIDs)
        let capabilities = try A2UISurfaceStore().rendererCapabilities()

        // When
        let sent = try XCTUnwrap(
            JSONSerialization.jsonObject(with: metadata.jsonUTF8Data()) as? [String: Any]
        )
        let encoded = try JSONEncoder().encode(capabilities)
        let advertised = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        // Then
        XCTAssertEqual(sent["a2uiRendererCapabilities"] as? NSDictionary, advertised as NSDictionary)
    }
}

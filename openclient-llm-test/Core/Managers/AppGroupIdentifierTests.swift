//
//  AppGroupIdentifierTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The App Group identifier is repeated in every target's entitlements and stores. A target that
/// names a different group reads an empty container without failing, so they must stay equal.
@MainActor
final class AppGroupIdentifierTests: XCTestCase {
    // MARK: - Properties

    private static let entitlementsPaths = [
        "openclient-llm/Resources/openclient-llm.entitlements",
        "openclient-llm-macOS/Resources/openclient-llm-macOS.entitlements",
        "ShareExtension/Resources/ShareExtension.entitlements",
        "WidgetsExtension-iOS/Resources/WidgetsExtension.entitlements",
        "WidgetsExtension-macOS/Resources/WidgetsExtension-macOS.entitlements"
    ]

    // MARK: - Tests

    func test_stores_nameTheSameAppGroup() throws {
        // Given
        let extensionStore = try String(
            contentsOf: repositoryURL.appendingPathComponent("ShareExtension/App/Models/ShareExtensionStore.swift"),
            encoding: .utf8
        )

        // Then
        XCTAssertEqual(ShareExtensionStore.groupIdentifier, AppGroupStore.suiteName)
        XCTAssertTrue(extensionStore.contains("groupIdentifier = \"\(AppGroupStore.suiteName)\""))
    }

    func test_entitlements_grantTheAppGroupTheStoresUse() throws {
        for path in Self.entitlementsPaths {
            // Given
            let data = try Data(contentsOf: repositoryURL.appendingPathComponent(path))

            // When
            let entitlements = try XCTUnwrap(
                PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            )

            // Then
            XCTAssertEqual(
                entitlements["com.apple.security.application-groups"] as? [String],
                [AppGroupStore.suiteName],
                path
            )
        }
    }
}

// MARK: - Private

private extension AppGroupIdentifierTests {
    var repositoryURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

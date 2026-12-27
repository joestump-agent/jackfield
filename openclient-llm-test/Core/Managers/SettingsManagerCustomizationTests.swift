//
//  SettingsManagerCustomizationTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Settings Manager Customization Tests
//
// The stored customization model selection: persistence across manager instances, clearing to
// None and removal by Reset App Data.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

@MainActor
final class SettingsManagerCustomizationTests: XCTestCase {
    // MARK: - Properties

    private var sut: SettingsManager!
    private var defaults: UserDefaults!
    private let suiteName = "wtf.stump.jackfield.test.customization.\(UUID().uuidString)"

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()

        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        sut = SettingsManager(defaults: defaults, keychainManager: MockKeychainManager())
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        sut = nil
        defaults = nil

        try await super.tearDown()
    }

    // MARK: - Tests

    func test_getSelectedCustomizationModelId_noSavedSelection_returnsNil() {
        // Then
        XCTAssertNil(sut.getSelectedCustomizationModelId())
    }

    func test_setSelectedCustomizationModelId_persistsAcrossManagerInstances() {
        // When
        sut.setSelectedCustomizationModelId("gpt-5.2")
        let restored = SettingsManager(defaults: defaults, keychainManager: MockKeychainManager())

        // Then
        XCTAssertEqual(restored.getSelectedCustomizationModelId(), "gpt-5.2")
    }

    func test_setSelectedCustomizationModelId_nil_clearsSavedSelection() {
        // Given
        sut.setSelectedCustomizationModelId("gpt-5.2")

        // When
        sut.setSelectedCustomizationModelId(nil)

        // Then
        XCTAssertNil(sut.getSelectedCustomizationModelId())
    }

    func test_deleteAll_savedSelection_removesCustomizationModelId() {
        // Given
        sut.setSelectedCustomizationModelId("gpt-5.2")

        // When
        sut.deleteAll()
        let restored = SettingsManager(defaults: defaults, keychainManager: MockKeychainManager())

        // Then
        XCTAssertNil(restored.getSelectedCustomizationModelId())
    }
}

//
//  SettingsManagerSkillsTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SettingsManagerSkillsTests: XCTestCase {
    func test_getEnabledSkillIds_legacyRecordsWithoutScope_returnStoredIds() throws {
        // Given
        let suite = "wtf.stump.jackfield.tests.skills-legacy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sut = SettingsManager(defaults: defaults, keychainManager: MockKeychainManager())
        defaults.set(["litellm_skill_b", "litellm_skill_a"], forKey: SettingsManager.Keys.enabledSkillIds)

        // When
        let ids = sut.getEnabledSkillIds()

        // Then
        XCTAssertEqual(ids, ["litellm_skill_b", "litellm_skill_a"])
    }

    func test_setEnabledSkillIds_roundTripsUnderCurrentScope() throws {
        // Given
        let suite = "wtf.stump.jackfield.tests.skills-roundtrip.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sut = SettingsManager(defaults: defaults, keychainManager: MockKeychainManager())

        // When
        sut.setEnabledSkillIds(["litellm_skill_b", "litellm_skill_a"])

        // Then
        XCTAssertEqual(sut.getEnabledSkillIds(), ["litellm_skill_a", "litellm_skill_b"])
        XCTAssertEqual(
            defaults.string(forKey: SettingsManager.Keys.enabledSkillScope),
            sut.getMCPAuthorizationScope()
        )
    }

    func test_getEnabledSkillIds_afterScopeRotation_returnsEmptyUntilRewritten() throws {
        // Given
        let suite = "wtf.stump.jackfield.tests.skills-rotation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sut = SettingsManager(defaults: defaults, keychainManager: MockKeychainManager())
        sut.setEnabledSkillIds(["litellm_skill_a"])
        XCTAssertTrue(sut.rotateMCPAuthorizationScope())

        // When
        let idsAfterRotation = sut.getEnabledSkillIds()

        // Then
        XCTAssertTrue(idsAfterRotation.isEmpty)

        // When
        sut.setEnabledSkillIds(["litellm_skill_b"])

        // Then
        XCTAssertEqual(sut.getEnabledSkillIds(), ["litellm_skill_b"])
    }

    func test_setEnabledSkillIds_postsNotificationOnlyWhenValuesChange() throws {
        // Given
        let suite = "wtf.stump.jackfield.tests.skills-notification.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sut = SettingsManager(defaults: defaults, keychainManager: MockKeychainManager())
        var notificationCount = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .skillSettingsDidChange, object: nil, queue: nil
        ) { _ in notificationCount += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        // When
        sut.setEnabledSkillIds(["litellm_skill_a"])
        sut.setEnabledSkillIds(["litellm_skill_a"])
        sut.setEnabledSkillIds(["litellm_skill_b"])

        // Then
        XCTAssertEqual(notificationCount, 2)
    }
}

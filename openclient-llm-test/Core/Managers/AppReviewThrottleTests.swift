//
//  AppReviewThrottleTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AppReviewThrottleTests: XCTestCase {
    // MARK: - Properties

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var currentDate = Date(timeIntervalSince1970: 1_000_000)

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "AppReviewThrottleTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_recordEventAndCheckPrompt_firstEvent_doesNotPrompt() {
        // Given
        let throttle = makeThrottle()

        // When
        let shouldPrompt = throttle.recordEventAndCheckPrompt()

        // Then
        XCTAssertFalse(shouldPrompt)
    }

    func test_recordEventAndCheckPrompt_enoughEventsTooSoonAfterFirstEvent_doesNotPrompt() {
        // Given
        let throttle = makeThrottle()

        // When
        let results = recordEvents(AppReviewThrottle.minimumEventCount, with: throttle)

        // Then
        XCTAssertFalse(results.contains(true))
    }

    func test_recordEventAndCheckPrompt_enoughEventsAndDays_promptsOnce() {
        // Given
        let throttle = makeThrottle()
        _ = throttle.recordEventAndCheckPrompt()
        advance(days: AppReviewThrottle.minimumDaysSinceFirstEvent)

        // When
        let results = recordEvents(AppReviewThrottle.minimumEventCount * 3, with: throttle)

        // Then
        XCTAssertEqual(results.filter { $0 }.count, 1)
        XCTAssertEqual(results.firstIndex(of: true), AppReviewThrottle.minimumEventCount - 2)
    }

    func test_recordEventAndCheckPrompt_newVersionBeforeCooldownEnds_doesNotPrompt() {
        // Given
        primeAndPrompt(with: makeThrottle(appVersion: "1.0"))
        advance(days: AppReviewThrottle.minimumDaysBetweenPrompts - 1)

        // When
        let results = recordEvents(AppReviewThrottle.minimumEventCount, with: makeThrottle(appVersion: "1.1"))

        // Then
        XCTAssertFalse(results.contains(true))
    }

    func test_recordEventAndCheckPrompt_sameVersionAfterCooldown_doesNotPrompt() {
        // Given
        primeAndPrompt(with: makeThrottle(appVersion: "1.0"))
        advance(days: AppReviewThrottle.minimumDaysBetweenPrompts)

        // When
        let results = recordEvents(AppReviewThrottle.minimumEventCount, with: makeThrottle(appVersion: "1.0"))

        // Then
        XCTAssertFalse(results.contains(true))
    }

    func test_recordEventAndCheckPrompt_newVersionAfterCooldown_promptsAgain() {
        // Given
        primeAndPrompt(with: makeThrottle(appVersion: "1.0"))
        advance(days: AppReviewThrottle.minimumDaysBetweenPrompts)

        // When
        let results = recordEvents(AppReviewThrottle.minimumEventCount, with: makeThrottle(appVersion: "1.1"))

        // Then
        XCTAssertTrue(results.contains(true))
    }
}

// MARK: - Private

private extension AppReviewThrottleTests {
    func makeThrottle(appVersion: String? = "1.0") -> AppReviewThrottle {
        AppReviewThrottle(defaults: defaults, appVersion: appVersion) { [unowned self] in currentDate }
    }

    func advance(days: Int) {
        currentDate = currentDate.addingTimeInterval(TimeInterval(days) * 86_400)
    }

    func recordEvents(_ count: Int, with throttle: AppReviewThrottle) -> [Bool] {
        (0..<count).map { _ in throttle.recordEventAndCheckPrompt() }
    }

    func primeAndPrompt(with throttle: AppReviewThrottle) {
        _ = throttle.recordEventAndCheckPrompt()
        advance(days: AppReviewThrottle.minimumDaysSinceFirstEvent)
        let results = recordEvents(AppReviewThrottle.minimumEventCount, with: throttle)
        XCTAssertTrue(results.contains(true), "Expected the priming run to prompt")
    }
}

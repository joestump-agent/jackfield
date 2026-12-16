//
//  SettingsViewModelTests+Helpers.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 10/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest

// MARK: - Helpers

extension SettingsViewModelTests {
    func waitUntil(
        _ condition: @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        // Hosted CI runners stall for seconds at a time, so poll against a wall-clock
        // deadline: a stalled runner can need more scheduling turns than a fixed count
        // of yields allows, and each iteration hands the main actor back with a short
        // sleep so the event under test gets real time to arrive.
        if condition() { return }
        let deadline = ContinuousClock.now + Duration.seconds(10)
        while ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            if condition() { return }
        }
        XCTFail("Condition was not satisfied", file: file, line: line)
    }
}

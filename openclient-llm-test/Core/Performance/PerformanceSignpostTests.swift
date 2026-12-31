//
//  PerformanceSignpostTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/30/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class PerformanceSignpostTests: XCTestCase {
    override func tearDown() {
        PerformanceSignpost.cancel(.chatOpen)
        super.tearDown()
    }

    func test_end_openInterval_closesIt() {
        PerformanceSignpost.begin(.chatOpen)
        XCTAssertTrue(PerformanceSignpost.isOpen(.chatOpen))

        PerformanceSignpost.end(.chatOpen)

        XCTAssertFalse(PerformanceSignpost.isOpen(.chatOpen))
    }

    func test_end_nothingOpen_doesNothing() {
        PerformanceSignpost.end(.chatOpen)

        XCTAssertFalse(PerformanceSignpost.isOpen(.chatOpen))
    }

    func test_begin_whileOpen_keepsOneInterval() {
        PerformanceSignpost.begin(.chatOpen)
        PerformanceSignpost.begin(.chatOpen)

        PerformanceSignpost.end(.chatOpen)

        XCTAssertFalse(PerformanceSignpost.isOpen(.chatOpen))
    }

    func test_cancel_openInterval_closesIt() {
        PerformanceSignpost.begin(.chatOpen)

        PerformanceSignpost.cancel(.chatOpen)

        XCTAssertFalse(PerformanceSignpost.isOpen(.chatOpen))
    }

    func test_name_everyInterval_isUnique() {
        let names = PerformanceSignpost.Interval.allCases.map { "\($0.name)" }

        XCTAssertEqual(Set(names).count, names.count)
    }
}

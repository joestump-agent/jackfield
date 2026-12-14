//
//  MemoryCloudSyncSchedulerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class MemoryCloudSyncSchedulerTests: XCTestCase {
    func test_run_syncsAtOnceAndRepeatsAfterFailuresUntilCancelled() async throws {
        // Given
        let manager = MockMemoryManager()
        manager.synchronizeMemoryCloudError = APIError.serverUnreachable
        let sut = MemoryCloudSyncScheduler(memoryManager: manager, interval: .milliseconds(20), minimumGap: .zero)

        // When
        let task = Task { await sut.run() }
        for _ in 0..<200 where manager.synchronizeMemoryCloudCallCount < 3 {
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        await task.value

        // Then
        let count = manager.synchronizeMemoryCloudCallCount
        XCTAssertGreaterThanOrEqual(count, 3)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(manager.synchronizeMemoryCloudCallCount, count)
    }

    func test_run_restartedWithinTheMinimumGap_syncsOnce() async {
        let manager = MockMemoryManager()
        let sut = MemoryCloudSyncScheduler(memoryManager: manager, interval: .seconds(60), minimumGap: .seconds(60))

        for _ in 0..<3 {
            let task = Task { await sut.run() }
            await Task.yield()
            task.cancel()
            await task.value
        }

        XCTAssertLessThanOrEqual(manager.synchronizeMemoryCloudCallCount, 1)
    }
}
